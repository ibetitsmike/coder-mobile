package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.conversation.RunningUpload
import com.coder.agents.conversation.RunningUploads
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.selects.select
import kotlinx.coroutines.withContext
import okio.Buffer
import okio.ByteString
import okio.ByteString.Companion.toByteString

internal class FileNotSaved(cause: Throwable) : IOException(cause)

internal data class ShareTarget(
    val file: File,
    val media: String,
    val owner: Any,
)

internal enum class UploadAnswer { Upload, Replace, KeepBoth }

internal class FileTransfer(
    name: String,
    val share: ShareTarget? = null,
    override val download: Boolean = true,
    val workspaceId: String? = null,
    val agentId: String? = null,
) : RunningUpload {
    sealed interface State {
        data object Running : State
        data class Asking(
            val reason: UploadQuestion,
            val canReplace: Boolean = reason == FileEnd.Exists,
        ) : State {
            val answer = CompletableDeferred<UploadAnswer>()
        }
        data object Finished : State
        data class Failed(val error: Exception) : State
    }

    var name: String = name
        private set
    var done by mutableLongStateOf(0L)
        private set
    var total by mutableStateOf<Long?>(null)
        private set
    var state by mutableStateOf<State>(State.Running)
        private set

    override val sent: Long get() = done
    override val size: Long? get() = total

    private var shareOpened = false
    internal var cancellationRequested = false
        private set

    internal fun requestCancellation() {
        cancellationRequested = true
    }

    internal fun progress(done: Long, total: Long?) {
        this.done = done
        this.total = total
    }

    internal fun rename(name: ByteString) {
        this.name = name.utf8()
    }

    internal fun ask(reason: UploadQuestion, canReplace: Boolean = reason == FileEnd.Exists): State.Asking {
        val asking = State.Asking(reason, canReplace)
        state = asking
        return asking
    }

    internal fun running() {
        state = State.Running
    }

    internal fun finish(error: Exception?) {
        state = error?.let { State.Failed(it) } ?: State.Finished
    }

    internal fun takeShare(owner: Any): FileTransfer? {
        if (state != State.Finished || share?.owner !== owner || shareOpened) return null
        shareOpened = true
        return this
    }
}


private data class ChangeListener(
    val workspaceId: String,
    val agentId: String,
    val changed: () -> Unit,
)

/** One account-wide transfer, independent of the files page that started it. */
internal class FileTransfers(internal val scope: CoroutineScope) {
    var current by mutableStateOf<FileTransfer?>(null)
        private set
    private var job: Job? = null
    private val listeners = mutableSetOf<ChangeListener>()

    fun listen(workspaceId: String, agentId: String, changed: () -> Unit): () -> Unit {
        val listener = ChangeListener(workspaceId, agentId, changed)
        listeners += listener
        return { listeners -= listener }
    }

    fun start(
        transfer: FileTransfer,
        files: WorkspaceFiles,
        path: ByteString,
        open: () -> OutputStream,
        discard: () -> Unit,
    ): Boolean {
        if (busy(current)) return false
        current = transfer
        job = scope.launch {
            var target: TargetOutputStream? = null
            var failure: Exception? = null
            try {
                val sink = withContext(Dispatchers.IO) {
                    try {
                        TargetOutputStream(open()).also { target = it }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        throw FileNotSaved(e)
                    }
                }
                RunningUploads.track(transfer) {
                    files.download(path, sink) { done, total -> transfer.progress(done, total) }
                }
            } catch (e: CancellationException) {
                failure = e
            } catch (e: Exception) {
                failure = e
            } finally {
                withContext(NonCancellable) {
                    if (transfer.cancellationRequested) failure = CancellationException()
                    withContext(Dispatchers.IO) {
                        val closeFailure = runCatching { target?.close() }.exceptionOrNull()
                        if (failure == null && closeFailure != null) {
                            failure = closeFailure as? Exception ?: FileNotSaved(closeFailure)
                        }
                        if (failure != null) {
                            val _ = runCatching { discard() }
                        }
                    }
                    // FileSession and its socket belong to the scope, not the IO dispatcher.
                    val _ = runCatching { files.close() }
                    transfer.finish(failure)
                    if (failure is CancellationException && current === transfer) {
                        current = null
                        job = null
                    }
                }
            }
        }
        return true
    }

    fun upload(
        transfer: FileTransfer,
        changes: FileChanges,
        folder: ByteString,
        name: ByteString,
        entries: List<FileEntry> = emptyList(),
        open: () -> InputStream,
    ): Boolean {
        if (busy(current)) return false
        current = transfer
        transfer.rename(name)
        job = scope.launch {
            var pending: FileChanges.PendingUpload? = null
            var failure: Exception? = null
            var saved = false
            var saving = false
            var number = 0
            var replace = false
            try {
                if (unusualUploadName(name)) {
                    waitForAnswer(transfer, null, UploadQuestion.UnusualName, canReplace = false)
                }
                val existing = entries.firstOrNull { it.name == name }
                if (existing != null) {
                    val reason = if (existing.link) FileEnd.Link else FileEnd.Exists
                    when (waitForAnswer(
                        transfer, null, reason,
                        canReplace = reason == FileEnd.Exists && existing.kind == FileKind.File,
                    )) {
                        UploadAnswer.Upload -> Unit
                        UploadAnswer.Replace -> replace = true
                        UploadAnswer.KeepBoth -> number = firstFreeNumber(name, entries)
                    }
                }
                val upload = RunningUploads.track(transfer) {
                    openUpload(transfer, changes, folder, name, open)
                }
                pending = upload
                // Above 0 the person chose Keep both, and a numbered name is never replaced.
                while (!saved) {
                    val target = if (number == 0) name else keepBothName(name, number)
                    transfer.rename(target)
                    saving = true
                    try {
                        RunningUploads.track(transfer) { upload.save(target, replace) }
                        saved = true
                    } catch (e: FileFailure) {
                        saving = false
                        if (e.end == FileEnd.Gone && replace) {
                            // Nothing is left to replace, and a new name overwrites nothing.
                            replace = false
                            continue
                        }
                        if (e.end != FileEnd.Exists && e.end != FileEnd.Link) throw e
                        val canReplace = e.end == FileEnd.Exists && !replace
                        replace = (number == 0 || e.end == FileEnd.Link) &&
                            waitForAnswer(transfer, upload, e.end, canReplace) == UploadAnswer.Replace
                        if (!replace && ++number > 99) throw e
                    }
                }
            } catch (e: CancellationException) {
                failure = e
            } catch (e: Exception) {
                failure = e
            } finally {
                withContext(NonCancellable) {
                    if (transfer.cancellationRequested) failure = CancellationException()
                    val _ = runCatching { pending?.discard() }
                    transfer.finish(failure)
                    if (failure is CancellationException && current === transfer) {
                        current = null
                        job = null
                    }
                    if (saved || failure is ChangeUnknown ||
                        (failure is CancellationException && saving)
                    ) {
                        notifyChanged(transfer)
                    }
                }
            }
        }
        return true
    }

    fun replace() {
        val transfer = current ?: return
        val asking = transfer.state as? FileTransfer.State.Asking ?: return
        if (asking.reason == FileEnd.Exists && asking.canReplace) {
            asking.answer.complete(UploadAnswer.Replace)
        }
    }

    fun keepBoth() {
        val transfer = current ?: return
        val asking = transfer.state as? FileTransfer.State.Asking ?: return
        if (asking.reason == FileEnd.Exists || asking.reason == FileEnd.Link) {
            asking.answer.complete(UploadAnswer.KeepBoth)
        }
    }

    fun confirmUpload() {
        val transfer = current ?: return
        val asking = transfer.state as? FileTransfer.State.Asking ?: return
        if (asking.reason == UploadQuestion.UnusualName) {
            asking.answer.complete(UploadAnswer.Upload)
        }
    }

    private suspend fun openUpload(
        transfer: FileTransfer,
        changes: FileChanges,
        folder: ByteString,
        name: ByteString,
        open: () -> InputStream,
    ): FileChanges.PendingUpload {
        var source: InputStream? = null
        try {
            val input = withContext(Dispatchers.IO) {
                try {
                    open().also { source = it }
                } catch (e: Exception) {
                    throw SourceFailed(e)
                }
            }
            return changes.upload(folder, name, input, transfer.total) { sent -> transfer.progress(sent, transfer.total) }
        } finally {
            withContext(NonCancellable + Dispatchers.IO) { runCatching { source?.close() } }
        }
    }

    private suspend fun waitForAnswer(
        transfer: FileTransfer,
        pending: FileChanges.PendingUpload?,
        reason: UploadQuestion,
        canReplace: Boolean = reason == FileEnd.Exists,
    ): UploadAnswer {
        val asking = transfer.ask(reason, canReplace)
        val answer = if (pending == null) {
            asking.answer.await()
        } else {
            select {
                asking.answer.onAwait { it }
                pending.ended.onJoin { throw IOException("File session is closed") }
            }
        }
        transfer.running()
        return answer
    }

    private fun firstFreeNumber(name: ByteString, entries: List<FileEntry>): Int {
        val names = entries.mapTo(mutableSetOf()) { it.name }
        return (1..99).firstOrNull { keepBothName(name, it) !in names }
            ?: throw FileFailure(FileEnd.Exists, "")
    }

    private fun notifyChanged(transfer: FileTransfer) {
        if (transfer.download) return
        for (listener in listeners.toList()) {
            if (listener.workspaceId == transfer.workspaceId && listener.agentId == transfer.agentId) {
                listener.changed()
            }
        }
    }

    private fun busy(transfer: FileTransfer?): Boolean =
        transfer?.state is FileTransfer.State.Running || transfer?.state is FileTransfer.State.Asking

    fun cancel() {
        val transfer = current ?: return
        if (!busy(transfer)) return
        transfer.requestCancellation()
        job?.cancel()
    }

    fun cancelShare(owner: Any) {
        val transfer = current ?: return
        if (transfer.share?.owner !== owner) return
        if (busy(transfer)) {
            cancel()
        } else {
            dismiss()
        }
    }

    fun openFinishedShare(owner: Any, resumed: Boolean, open: (FileTransfer) -> Unit): Boolean {
        if (!resumed) return false
        val transfer = current?.takeShare(owner) ?: return false
        try {
            open(transfer)
        } finally {
            if (current === transfer) dismiss()
        }
        return true
    }

    fun dismiss() {
        val transfer = current ?: return
        if (!busy(transfer)) {
            current = null
            job = null
        }
    }
}

private fun unusualUploadName(name: ByteString): Boolean {
    val text = name.utf8()
    return text.startsWith('.') || fileNameText(text) != text
}

internal fun keepBothName(name: ByteString, number: Int): ByteString {
    require(number in 1..99) { "Keep both name number must be from 1 to 99" }
    val bytes = name.toByteArray()
    val dot = bytes.indexOfLast { it == '.'.code.toByte() }
    val split = if (dot > 0 && dot < bytes.lastIndex) dot else bytes.size
    return Buffer()
        .write(bytes.copyOfRange(0, split).toByteString())
        .writeUtf8(" ($number)")
        .write(bytes.copyOfRange(split, bytes.size).toByteString())
        .readByteString()
}

/** Keeps provider and disk failures distinguishable from workspace read failures. */
private class TargetOutputStream(private val output: OutputStream) : OutputStream() {
    override fun write(b: Int) = target { output.write(b) }

    override fun write(b: ByteArray) = target { output.write(b) }

    override fun write(b: ByteArray, off: Int, len: Int) = target { output.write(b, off, len) }

    override fun flush() = target { output.flush() }

    override fun close() = target { output.close() }

    private fun target(block: () -> Unit) {
        try {
            block()
        } catch (e: FileNotSaved) {
            throw e
        } catch (e: Exception) {
            throw FileNotSaved(e)
        }
    }
}
