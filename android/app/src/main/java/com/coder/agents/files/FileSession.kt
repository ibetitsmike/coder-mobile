package com.coder.agents.files

import com.coder.agents.auth.Session
import com.coder.agents.auth.SocketFrame
import com.coder.agents.terminal.PtyRoute
import com.coder.agents.terminal.newTerminalToken
import com.coder.agents.terminal.TerminalSize
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.terminal.exitedCloseCode
import java.io.IOException
import java.security.SecureRandom
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.WebSocket
import okio.Buffer
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject

internal data class FileHost(val home: ByteString, val folder: ByteString, val blocked: Boolean)

internal class FilesUnavailable(val tool: String?) : IOException()

private const val maxFileLineBytes = 4L * 1024 * 1024
private const val maxFileAnswerCharacters = 8L * 1024 * 1024
private const val maxFileAnswerKeys = 100

internal fun fileCommand(nonce: String, length: Int): String =
    "exec /bin/sh -c 'stty raw -echo && printf \"%s load\\n\" \"\$1\" && eval \"\$(head -c \"\$2\")\"' coder-mobile-files $nonce $length"

internal fun newFileNonce(): String {
    val bytes = ByteArray(8).also(SecureRandom()::nextBytes)
    return bytes.joinToString("") { "%02x".format(it.toInt() and 0xff) }
}

internal fun workspaceFiles(
    session: Session,
    workspaceId: String,
    agentId: String,
    scope: CoroutineScope,
    read: (String) -> ByteArray,
    route: PtyRoute,
): WorkspaceFiles {
    val script = fileScript("browse", read)
    return WorkspaceFiles { fileSession(route, workspaceId, agentId, scope, script) }
}

internal fun workspaceChanges(
    session: Session,
    workspaceId: String,
    agentId: String,
    scope: CoroutineScope,
    read: (String) -> ByteArray,
    route: PtyRoute,
): FileChanges {
    val script = fileScript("change", read)
    return FileChanges { fileSession(route, workspaceId, agentId, scope, script) }
}

private fun fileSession(
    route: PtyRoute,
    workspaceId: String,
    agentId: String,
    scope: CoroutineScope,
    script: ByteString,
): FileSession {
    val nonce = newFileNonce()
    val target = TerminalTarget(
        workspaceId, agentId, newTerminalToken(), fileCommand(nonce, script.size), buffered = true,
    )
    return FileSession(route, target, script, nonce, scope)
}

// One script session. All calls come from one thread, the scope's, as in
// PtySession. A connection is never replaced: after it ends, later requests
// fail instead of replaying output from an earlier shell.
internal class FileSession(
    private val route: PtyRoute,
    private val target: TerminalTarget,
    private val script: ByteString,
    private val nonce: String,
    private val scope: CoroutineScope,
) {
    private class ActiveRequest(
        val id: String,
        val data: ByteString?,
    ) {
        val values = mutableMapOf<String, String>()
        var answerCharacters = 0L
        val answer = CompletableDeferred<FileAnswer>()
        var dataSent = false
    }

    private val startLock = Mutex()
    private val requestLock = Mutex()
    private val startup = CompletableDeferred<FileHost>()
    private val endedJob = Job()
    private val lines = LineBuffer()

    private var connection: Job? = null
    private var socket: WebSocket? = null
    private var ready = false
    private var scriptSent = false
    private var counter = 0
    private var active: ActiveRequest? = null

    var closed = false
        private set

    val ended: Job get() = endedJob

    suspend fun start(): FileHost {
        if (closed) throw IOException("File session is closed")
        startLock.withLock {
            if (closed) throw IOException("File session is closed")
            if (connection == null) connection = scope.launch { connect() }
        }
        val host = try {
            withTimeoutOrNull(30_000L) { startup.await() }
        } catch (e: CancellationException) {
            close()
            throw e
        }
        if (host == null) {
            close()
            throw IOException("File session did not become ready")
        }
        return host
    }

    suspend fun ask(
        operation: String,
        path: ByteString,
        vararg arguments: String,
        data: ByteString? = null,
        onSent: () -> Unit = {},
    ): FileAnswer {
        start()
        return requestLock.withLock {
            if (closed) throw IOException("File session is closed")
            val id = "$nonce-${++counter}"
            val pending = ActiveRequest(id, data)
            active = pending
            val fields = listOf(id, operation, path.base64()) + arguments
            try {
                sendInput(fields.joinToString(" ", postfix = "\n"), onSent = onSent)
                pending.answer.await()
            } catch (e: CancellationException) {
                // The script cannot abandon a request and start another one.
                close()
                throw e
            } catch (e: IOException) {
                close()
                throw e
            } catch (e: Exception) {
                close()
                throw IOException("Could not send file request", e)
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        endedJob.cancel()
        val current = socket
        val idle = ready && active == null && current != null
        if (idle) {
            try {
                sendInput("q quit\n", current)
            } catch (_: IOException) {
                // The delayed cancellation covers a socket that cannot accept input.
            }
            scope.launch {
                delay(2_000L)
                connection?.cancel()
            }
        } else {
            current?.cancel()
            connection?.cancel()
        }
        socket = null
        val error = IOException("File session is closed")
        if (!startup.isCompleted) startup.completeExceptionally(error)
        active?.answer?.completeExceptionally(error)
        active = null
    }

    private suspend fun connect() {
        try {
            val closing = route.connect(target, TerminalSize(24, 80)) { frame ->
                when (frame) {
                    is SocketFrame.Open -> {
                        if (closed) frame.socket.cancel() else socket = frame.socket
                    }
                    is SocketFrame.Bytes -> consume(frame.value)
                    is SocketFrame.Closing -> {}
                    is SocketFrame.Text -> {}
                }
            }
            connectionEnded(closing?.code)
        } catch (e: CancellationException) {
            if (!closed) connectionFailed(IOException("File session connection cancelled", e))
            throw e
        } catch (e: IOException) {
            connectionFailed(e)
        } catch (e: Throwable) {
            connectionFailed(IOException("File session connection failed", e))
        }
    }

    private fun connectionEnded(code: Int?) {
        if (closed) return
        socket = null
        val failure: IOException = if (!ready && code == exitedCloseCode) {
            FilesUnavailable(null)
        } else {
            IOException("File session connection ended")
        }
        if (!startup.isCompleted) startup.completeExceptionally(failure)
        active?.answer?.completeExceptionally(failure)
        close()
    }

    private fun connectionFailed(error: IOException) {
        if (closed) return
        val current = socket
        socket = null
        if (!startup.isCompleted) startup.completeExceptionally(error)
        active?.answer?.completeExceptionally(error)
        close()
        current?.cancel()
    }

    private fun consume(value: ByteString) {
        if (closed) return
        lines.add(value)
        while (!closed) {
            val line = lines.next() ?: break
            handleLine(line)
        }
        if (lines.waiting > maxFileLineBytes) {
            connectionFailed(IOException("File session line is too long"))
        }
    }

    private fun handleLine(line: String) {
        if (!ready) {
            when {
                line == "$nonce load" -> {
                    if (!scriptSent) {
                        scriptSent = true
                        sendInput(script.utf8())
                    }
                }
                line.startsWith("$nonce missing ") -> {
                    val tool = line.removePrefix("$nonce missing ")
                    if (!startup.isCompleted) startup.completeExceptionally(FilesUnavailable(tool))
                    close()
                }
                line.startsWith("$nonce ready ") -> readReady(line)
            }
            return
        }

        val pending = active ?: return
        val prefix = "${pending.id} "
        if (!line.startsWith(prefix)) return
        val body = line.removePrefix(prefix)
        val separator = body.indexOf(' ')
        val key = if (separator < 0) body else body.substring(0, separator)
        val value = if (separator < 0) "" else body.substring(separator + 1)
        when (key) {
            "go" -> {
                if (pending.data != null && !pending.dataSent) {
                    pending.dataSent = true
                    sendInput(pending.data.utf8())
                }
            }
            "end" -> {
                val endSeparator = value.indexOf(' ')
                val word = if (endSeparator < 0) value else value.substring(0, endSeparator)
                val encodedDetail = if (endSeparator < 0) "" else value.substring(endSeparator + 1)
                val detail = encodedDetail.decodeBase64()?.utf8() ?: ""
                val answer = FileAnswer(FileEnd.fromWord(word), detail, pending.values.toMap())
                active = null
                pending.answer.complete(answer)
            }
            else -> {
                val previous = pending.values.put(key, value)
                if (previous == null) pending.answerCharacters += key.length
                pending.answerCharacters += value.length - (previous?.length ?: 0)
                if (pending.values.size > maxFileAnswerKeys ||
                    pending.answerCharacters > maxFileAnswerCharacters
                ) {
                    connectionFailed(IOException("File session answer is too large"))
                }
            }
        }
    }

    private fun readReady(line: String) {
        val fields = line.removePrefix("$nonce ready ").split(' ')
        if (fields.size != 3) return
        val home = fields[0].decodeBase64() ?: return
        val folder = fields[1].decodeBase64() ?: return
        val blocked = fields[2].decodeBase64()?.utf8() ?: return
        ready = true
        startup.complete(FileHost(home, folder, blocked.isBlocked()))
    }

    private fun sendInput(text: String, target: WebSocket? = socket, onSent: () -> Unit = {}) {
        if (target == null) throw IOException("File session is not connected")
        var offset = 0
        while (offset < text.length) {
            var end = minOf(offset + 4096, text.length)
            // Do not split a surrogate pair between JSON input frames.
            if (end < text.length && Character.isHighSurrogate(text[end - 1]) &&
                Character.isLowSurrogate(text[end])
            ) end--
            val chunk = text.substring(offset, end)
            if (!target.send(JSONObject().put("data", chunk).toString().encodeUtf8())) {
                throw IOException("File session could not send input")
            }
            onSent()
            offset = end
        }
    }

    private fun String.isBlocked(): Boolean =
        this == "1" || equals("true", ignoreCase = true) || equals("t", ignoreCase = true)
}

// Buffer.indexOf starts at the unsearched suffix. Thus a long line split over
// many frames is scanned once, rather than rescanned from its beginning.
private class LineBuffer {
    private val buffer = Buffer()
    private var searched = 0L

    val waiting: Long get() = buffer.size

    fun add(value: ByteString) {
        buffer.write(value)
    }

    fun next(): String? {
        val newline = buffer.indexOf(10.toByte(), searched)
        if (newline < 0) {
            searched = buffer.size
            return null
        }
        if (newline > maxFileLineBytes) return null
        val line = buffer.readByteString(newline)
        buffer.readByteString(1)
        searched = 0
        return line.utf8().removeSuffix("\r")
    }
}
