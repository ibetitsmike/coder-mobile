package com.coder.agents.files

import java.io.IOException
import java.io.InputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString

private const val uploadBlock = 192_000
private const val partAnswerTimeout = 5_000L

internal data class Counted(val value: Int, val more: Boolean)

internal class ChangeUnknown(cause: Throwable) : IOException(cause)
internal class SourceFailed(cause: Throwable) : IOException(cause)

internal fun fileName(text: String): ByteString? {
    if (text.isEmpty() || text == "." || text == ".." || text.contains('/') || text.contains('\u0000')) {
        return null
    }
    return text.encodeUtf8()
}

internal class FileChanges(private val open: () -> FileSession) {
    private var current: FileSession? = null

    fun close() {
        current?.close()
        current = null
    }

    suspend fun count(folder: ByteString, name: ByteString, limit: Int): Counted {
        require(limit >= 0) { "File count limit must not be negative" }
        // change.sh counts the folder line too, so two extra lines reveal one entry over the limit.
        val probe = limit.toLong().plus(2).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        val answer = ask("count", folder, name.base64(), probe.toString(), unknown = false)
        val count = answer.count ?: throw IOException("File count returned no count")
        if (count < 0) throw IOException("File count is negative")
        return Counted(minOf(count, limit), count > limit)
    }

    /** [all] is for a folder, with what is in it. Without it the script refuses one. */
    suspend fun delete(folder: ByteString, name: ByteString, all: Boolean) {
        ask("rm", folder, name.base64(), *(if (all) arrayOf("folder") else emptyArray()))
    }

    suspend fun newFolder(folder: ByteString, name: ByteString) {
        ask("mkdir", folder, name.base64())
    }

    suspend fun upload(
        folder: ByteString,
        name: ByteString,
        source: InputStream,
        size: Long? = null,
        progress: (sent: Long) -> Unit,
    ): PendingUpload {
        val own = FileChanges(open)
        try {
            val session = own.session()
            own.askOn(session, "new", folder, name.base64(), unknown = false, waitOnCancel = true)
            val checksum = Cksum()
            var sent = 0L
            while (true) {
                currentCoroutineContext().ensureActive()
                val bytes = readSource(source) ?: break
                currentCoroutineContext().ensureActive()
                checksum.update(bytes)
                val answer = own.part(session, bytes) {
                    sent += bytes.size
                    progress(sent)
                }
                if (answer.end != FileEnd.Ok) throw FileFailure(answer.end, answer.detail)
                if (bytes.size < uploadBlock) break
            }
            currentCoroutineContext().ensureActive()
            // A broken provider can end its stream without an error, and the checksum fits the short file.
            if (size != null && sent < size) throw SourceFailed(IOException("File source ended early"))
            val answer = own.askOn(session, "check", "/".encodeUtf8(), unknown = false, waitOnCancel = true)
            if (answer.sum?.trim() != checksum.result()) throw FileChanged()
            return PendingUpload(own, session)
        } catch (e: Throwable) {
            own.close()
            throw e
        }
    }

    private suspend fun readSource(source: InputStream): ByteArray? {
        try {
            return withContext(Dispatchers.IO) {
                val buffer = ByteArray(uploadBlock)
                var size = 0
                while (size < buffer.size) {
                    val read = source.read(buffer, size, buffer.size - size)
                    if (read < 0) break
                    if (read == 0) throw IOException("File source returned no bytes")
                    size += read
                }
                if (size == 0) null else buffer.copyOf(size)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: SourceFailed) {
            throw e
        } catch (e: Exception) {
            throw SourceFailed(e)
        }
    }

    private suspend fun part(session: FileSession, bytes: ByteArray, onOk: () -> Unit): FileAnswer {
        val encoded = bytes.toByteString().base64().encodeUtf8()
        return finishRequest(session) {
            val answer = session.ask("part", "/".encodeUtf8(), encoded.size.toString(), data = encoded)
            if (answer.end == FileEnd.Ok) onOk()
            answer
        }
    }

    // A request cannot be abandoned in the script. Let it finish without
    // inheriting cancellation, then quit the session before returning.
    private suspend fun <T> finishRequest(session: FileSession, request: suspend () -> T): T {
        val requestScope = CoroutineScope(currentCoroutineContext().minusKey(Job) + SupervisorJob())
        val pending = requestScope.async { request() }
        try {
            val result = pending.await()
            requestScope.cancel()
            return result
        } catch (e: CancellationException) {
            withContext(NonCancellable) {
                withTimeoutOrNull(partAnswerTimeout) { runCatching { pending.await() } }
                session.close()
                requestScope.cancel()
            }
            throw e
        } catch (e: Throwable) {
            requestScope.cancel()
            throw e
        }
    }

    private suspend fun ask(
        operation: String,
        path: ByteString,
        vararg arguments: String,
        data: ByteString? = null,
        unknown: Boolean = true,
    ): FileAnswer = askOn(session(), operation, path, *arguments, data = data, unknown = unknown)

    private suspend fun askOn(
        session: FileSession,
        operation: String,
        path: ByteString,
        vararg arguments: String,
        data: ByteString? = null,
        unknown: Boolean = true,
        waitOnCancel: Boolean = false,
    ): FileAnswer {
        var sent = false
        val answer = try {
            if (waitOnCancel) {
                finishRequest(session) {
                    session.ask(operation, path, *arguments, data = data, onSent = { sent = true })
                }
            } else {
                session.ask(operation, path, *arguments, data = data, onSent = { sent = true })
            }
        } catch (e: IOException) {
            if (unknown && sent) throw ChangeUnknown(e)
            throw e
        }
        if (answer.end != FileEnd.Ok) throw FileFailure(answer.end, answer.detail)
        return answer
    }

    private fun session(): FileSession {
        val existing = current
        if (existing != null && !existing.closed) return existing
        return open().also { current = it }
    }

    class PendingUpload internal constructor(
        private val owner: FileChanges,
        private val session: FileSession,
    ) {
        suspend fun save(name: ByteString, replace: Boolean) {
            owner.askOn(
                session, "save", "/".encodeUtf8(), name.base64(), if (replace) "replace" else "new",
                unknown = true, waitOnCancel = true,
            )
            owner.close()
        }

        val ended: Job get() = session.ended

        fun discard() {
            owner.close()
        }
    }
}
