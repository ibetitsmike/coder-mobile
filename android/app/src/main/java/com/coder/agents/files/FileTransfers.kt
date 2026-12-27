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
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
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

internal class FileTransfer(
    name: String,
    val share: ShareTarget? = null,
    download: Boolean = true,
    val workspaceId: String? = null,
    val agentId: String? = null,
) : RunningUpload {
    sealed interface State {
        data object Running : State
        data class Asking(val reason: FileEnd) : State
        data object Finished : State
        data class Failed(val error: Exception) : State
    }

    var name: String = name
        private set
    override var download: Boolean = download
        internal set
    var done by mutableLongStateOf(0L)
        private set
    var total by mutableStateOf<Long?>(null)
        private set
    var state by mutableStateOf<State>(State.Running)
        internal set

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

    internal fun finish(error: Exception?) {
        state = error?.let { State.Failed(it) } ?: State.Finished
    }

    internal fun takeShare(owner: Any): FileTransfer? {
        if (state != State.Finished || share?.owner !== owner || shareOpened) return null
        shareOpened = true
        return this
    }
}

internal typealias FileTransferState = FileTransfer.State

private sealed interface UploadResult {
    val pending: FileChanges.PendingUpload

    data class Saved(override val pending: FileChanges.PendingUpload, val name: ByteString) : UploadResult
    data class Asking(
        override val pending: FileChanges.PendingUpload,
        val name: ByteString,
        val reason: FileEnd,
    ) : UploadResult
}

private class UploadOperation(val transfer: FileTransfer) {
    var pending: FileChanges.PendingUpload? = null
    var askedName: ByteString? = null
    var keepBothBase: ByteString? = null
    var keepBothNumber = 0
    var job: Job? = null
    var askingJob: Job? = null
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
    private var operation: UploadOperation? = null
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
        operation = null
        transfer.download = true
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
                        if (failure != null) runCatching { discard() }
                    }
                    // FileSession and its socket belong to the scope, not the IO dispatcher.
                    runCatching { files.close() }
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
        open: () -> InputStream,
    ): Boolean {
        if (busy(current)) return false
        operation = null
        transfer.download = false
        current = transfer
        transfer.rename(name)
        val own = UploadOperation(transfer)
        operation = own
        own.job = scope.launch {
            try {
                val result = RunningUploads.track(transfer) {
                    own.pending = openUpload(transfer, changes, folder, name, open)
                    savePending(own, name, replace = false, keepBoth = false)
                }
                applyUploadResult(own, result)
            } catch (e: CancellationException) {
                failUpload(own, e)
            } catch (e: Exception) {
                failUpload(own, e)
            }
        }
        return true
    }

    fun replace() {
        val own = operation ?: return
        val transfer = current ?: return
        if (own.transfer !== transfer) return
        val asking = transfer.state as? FileTransfer.State.Asking ?: return
        if (asking.reason != FileEnd.Exists) return
        val name = own.askedName ?: return
        own.keepBothBase = null
        own.keepBothNumber = 0
        save(own, name, replace = true, keepBoth = false)
    }

    fun keepBoth() {
        val own = operation ?: return
        val transfer = current ?: return
        if (own.transfer !== transfer) return
        val asking = transfer.state as? FileTransfer.State.Asking ?: return
        if (asking.reason != FileEnd.Exists && asking.reason != FileEnd.Link) return
        val asked = own.askedName ?: return
        val base = own.keepBothBase ?: asked.also { own.keepBothBase = it }
        val number = if (own.keepBothNumber == 0) 1 else own.keepBothNumber + 1
        if (number > 99) return
        own.keepBothNumber = number
        save(own, keepBothName(base, number), replace = false, keepBoth = true)
    }

    private fun save(own: UploadOperation, name: ByteString, replace: Boolean, keepBoth: Boolean) {
        val transfer = own.transfer
        if (current !== transfer || transfer.state !is FileTransfer.State.Asking) return
        own.askingJob?.cancel()
        own.askingJob = null
        transfer.state = FileTransfer.State.Running
        own.job = scope.launch {
            try {
                val result = RunningUploads.track(transfer) {
                    savePending(own, name, replace, keepBoth)
                }
                applyUploadResult(own, result)
            } catch (e: CancellationException) {
                failUpload(own, e)
            } catch (e: Exception) {
                failUpload(own, e)
            }
        }
    }

    private suspend fun openUpload(
        transfer: FileTransfer,
        changes: FileChanges,
        folder: ByteString,
        name: ByteString,
        open: () -> InputStream,
    ): FileChanges.PendingUpload {
        val source = try {
            withContext(Dispatchers.IO) { open() }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw SourceFailed(e)
        }
        var pending: FileChanges.PendingUpload? = null
        var failure: Throwable? = null
        try {
            pending = changes.upload(folder, name, source) { sent ->
                transfer.progress(sent, transfer.total)
            }
            return pending
        } catch (e: Throwable) {
            failure = e
            throw e
        } finally {
            val closeFailure = withContext(NonCancellable + Dispatchers.IO) {
                runCatching { source.close() }.exceptionOrNull()
            }
            if (closeFailure != null) {
                pending?.discard()
                if (failure == null) throw SourceFailed(closeFailure)
            }
        }
    }

    private suspend fun savePending(
        own: UploadOperation,
        initialName: ByteString,
        replace: Boolean,
        keepBoth: Boolean,
    ): UploadResult {
        val pending = own.pending ?: throw IOException("Upload session is closed")
        val base = own.keepBothBase
        var name = initialName
        var number = own.keepBothNumber
        while (true) {
            try {
                pending.save(name, replace)
                return UploadResult.Saved(pending, name)
            } catch (e: FileFailure) {
                when (e.end) {
                    FileEnd.Exists -> {
                        if (keepBoth && base != null) {
                            if (number >= 99) throw e
                            number++
                            own.keepBothNumber = number
                            name = keepBothName(base, number)
                            continue
                        }
                        return UploadResult.Asking(pending, name, FileEnd.Exists)
                    }
                    FileEnd.Link -> return UploadResult.Asking(pending, name, FileEnd.Link)
                    else -> throw e
                }
            }
        }
    }

    private fun applyUploadResult(own: UploadOperation, result: UploadResult) {
        val transfer = own.transfer
        if (operation !== own || current !== transfer) {
            result.pending.discard()
            return
        }
        when (result) {
            is UploadResult.Saved -> {
                own.pending = null
                own.askedName = null
                own.keepBothBase = null
                own.keepBothNumber = 0
                transfer.rename(result.name)
                transfer.finish(null)
                notifyChanged(transfer)
            }
            is UploadResult.Asking -> {
                own.askedName = result.name
                transfer.rename(result.name)
                transfer.state = FileTransfer.State.Asking(result.reason)
                own.job = null
                watchAsking(own)
            }
        }
    }

    private fun watchAsking(own: UploadOperation) {
        val transfer = own.transfer
        own.askingJob = scope.launch {
            try {
                own.pending?.awaitClosed()
                if (operation !== own || current !== transfer ||
                    transfer.state !is FileTransfer.State.Asking
                ) return@launch
                own.pending?.discard()
                own.pending = null
                own.askedName = null
                transfer.finish(ChangeUnknown(IOException("File session is closed")))
                operation = null
            } catch (_: CancellationException) {
            }
        }
    }

    private suspend fun failUpload(own: UploadOperation, error: Exception) {
        withContext(NonCancellable) {
            own.askingJob?.cancel()
            own.askingJob = null
            own.pending?.discard()
            own.pending = null
            own.askedName = null
            own.keepBothBase = null
            own.keepBothNumber = 0
            if (operation === own && current === own.transfer) {
                own.transfer.finish(error)
                if (error is CancellationException) {
                    current = null
                    operation = null
                }
            }
        }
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
        when (transfer.state) {
            is FileTransfer.State.Running -> {
                transfer.requestCancellation()
                val own = operation
                if (own?.transfer === transfer) {
                    own.askingJob?.cancel()
                    own.job?.cancel()
                } else {
                    job?.cancel()
                }
            }
            is FileTransfer.State.Asking -> {
                val own = operation
                own?.askingJob?.cancel()
                own?.pending?.discard()
                if (own != null) {
                    own.pending = null
                    own.askedName = null
                    own.keepBothBase = null
                    own.keepBothNumber = 0
                }
                transfer.finish(CancellationException())
                if (current === transfer) {
                    current = null
                    job = null
                    if (operation === own) operation = null
                }
            }
            else -> {
            }
        }
    }

    fun cancelShare(owner: Any) {
        val transfer = current ?: return
        if (transfer.share?.owner !== owner) return
        if (transfer.state is FileTransfer.State.Running) cancel() else dismiss()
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
        if (transfer.state !is FileTransfer.State.Running && transfer.state !is FileTransfer.State.Asking) {
            current = null
            job = null
            if (operation?.transfer === transfer) operation = null
        }
    }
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
