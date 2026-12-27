package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.conversation.RunningUpload
import com.coder.agents.conversation.RunningUploads
import java.io.File
import java.io.IOException
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okio.ByteString

internal class FileNotSaved(cause: Throwable) : IOException(cause)

internal data class ShareTarget(
    val file: File,
    val media: String,
    val owner: Any,
)

internal class FileTransfer(
    val name: String,
    val share: ShareTarget? = null,
) : RunningUpload {
    sealed interface State {
        data object Running : State
        data object Finished : State
        data class Failed(val error: Exception) : State
    }

    var done by mutableLongStateOf(0L)
        private set
    var total by mutableStateOf<Long?>(null)
        private set
    var state by mutableStateOf<State>(State.Running)
        private set

    override val sent: Long get() = done
    override val size: Long? get() = total
    override val download: Boolean = true

    private var shareOpened = false
    internal var cancellationRequested = false
        private set

    internal fun requestCancellation() {
        cancellationRequested = true
    }

    internal fun progress(done: Long, total: Long) {
        this.done = done
        this.total = total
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

/** One account-wide transfer, independent of the files page that started it. */
internal class FileTransfers(private val scope: CoroutineScope) {
    var current by mutableStateOf<FileTransfer?>(null)
        private set
    private var job: Job? = null

    fun start(
        transfer: FileTransfer,
        files: WorkspaceFiles,
        path: ByteString,
        open: () -> OutputStream,
        discard: () -> Unit,
    ): Boolean {
        if (current?.state is FileTransfer.State.Running) return false
        current = transfer
        job = scope.launch {
            var target: TargetOutputStream? = null
            var failure: Exception? = null
            try {
                val output = withContext(Dispatchers.IO) {
                    try {
                        open()
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        throw FileNotSaved(e)
                    }
                }
                val sink = TargetOutputStream(output)
                target = sink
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

    fun cancel() {
        val transfer = current
        if (transfer?.state is FileTransfer.State.Running) {
            transfer.requestCancellation()
            job?.cancel()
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
        if (transfer.state !is FileTransfer.State.Running) {
            current = null
            job = null
        }
    }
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
