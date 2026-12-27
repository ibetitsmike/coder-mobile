package com.coder.agents.files

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.conversation.RunningUpload
import com.coder.agents.conversation.RunningUploads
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

internal class FileTransfer(
    val name: String,
    val workspaceId: String,
    val agentId: String,
    val share: Boolean,
) {
    sealed interface State {
        data object Running : State
        data object Finished : State
        data class Failed(val error: Exception) : State
    }

    var done by mutableStateOf(0L)
        private set
    var total by mutableStateOf<Long?>(null)
        private set
    var state by mutableStateOf<State>(State.Running)
        private set

    internal fun progress(done: Long, total: Long) {
        this.done = done
        this.total = total
    }

    internal fun finish(error: Exception?) {
        state = error?.let { State.Failed(it) } ?: State.Finished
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
            val running = RunningUpload(size = null, download = true)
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
                RunningUploads.track(running) {
                    files.download(path, sink) { done, total ->
                        transfer.progress(done, total)
                        running.size = total
                        running.sent = done
                        RunningUploads.update(running)
                    }
                }
            } catch (e: CancellationException) {
                failure = e
            } catch (e: Exception) {
                failure = e
            } finally {
                withContext(NonCancellable) {
                    withContext(Dispatchers.IO) {
                        val closeFailure = runCatching { target?.close() }.exceptionOrNull()
                        if (failure == null && closeFailure != null) {
                            failure = closeFailure as? Exception ?: FileNotSaved(closeFailure)
                        }
                        if (failure != null) runCatching { discard() }
                        runCatching { files.close() }
                    }
                    transfer.finish(failure)
                }
            }
        }
        return true
    }

    fun cancel() {
        if (current?.state is FileTransfer.State.Running) job?.cancel()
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
