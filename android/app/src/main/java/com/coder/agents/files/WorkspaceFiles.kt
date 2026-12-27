package com.coder.agents.files

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.OutputStream
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString

private const val listLimit = 5_000
private const val findLimit = 500
private const val readBlock = 262_144

internal data class Listing(val folder: ByteString, val entries: List<FileEntry>, val more: Boolean)

internal class FileTooLarge(val size: Long) : IOException()
internal class FileChanged : IOException()

internal class WorkspaceFiles(private val open: () -> FileSession) {
    private var current: FileSession? = null
    private var answeredSession: FileSession? = null
    private var closeVersion = 0L

    fun close() {
        closeVersion++
        current?.close()
        current = null
        answeredSession = null
    }

    /** A transfer gets its own session and close lifecycle, never the browser's. */
    fun newSession(): WorkspaceFiles = WorkspaceFiles(open)

    suspend fun host(): FileHost = request { it.start() }

    suspend fun list(folder: ByteString): Listing = listing("ls", folder, listLimit, null, sort = true)

    suspend fun find(folder: ByteString, text: String): Listing {
        val escaped = buildString {
            for (char in text) {
                if (char == '*' || char == '?' || char == '[' || char == '\\') append('\\')
                append(char)
            }
        }
        return listing("find", folder, findLimit, "*$escaped*", sort = false)
    }

    suspend fun read(path: ByteString, limit: Int): ByteArray {
        val initial = ask("at", path)
        val size = initial.stat().size
        if (size > limit.toLong()) throw FileTooLarge(size)

        val output = ByteArrayOutputStream()
        var done = 0L
        var block = 0L
        while (true) {
            val answer = ask("read", path, readBlock.toString(), block.toString())
            val data = answer.data ?: throw IOException("File read returned no data")
            if (data.size > 0) {
                done += data.size
                if (done > limit.toLong()) throw FileTooLarge(done)
                output.write(data.toByteArray())
            }
            if (data.size < readBlock) break
            block++
        }
        return output.toByteArray()
    }

    suspend fun download(
        path: ByteString,
        sink: OutputStream,
        progress: (done: Long, total: Long) -> Unit,
    ) {
        val initial = ask("at", path)
        val before = initial.stat()
        val checksum = Cksum()
        var done = 0L
        var block = 0L
        while (true) {
            // Once a block has been written, a new session cannot safely continue it.
            val firstBlock = block == 0L
            val answer = ask(
                "read", path, readBlock.toString(), block.toString(), resume = firstBlock,
            )
            val data = answer.data ?: throw IOException("File read returned no data")
            val bytes = data.toByteArray()
            // Return target failures as values so coroutine stack recovery does not copy them.
            val writeFailure = withContext(Dispatchers.IO) { runCatching { sink.write(bytes) }.exceptionOrNull() }
            if (writeFailure != null) throw writeFailure
            checksum.update(bytes)
            done += bytes.size
            progress(done, before.size)
            if (data.size < readBlock) break
            block++
        }

        val final = ask("at", path, resume = false)
        val sum = ask("sum", path, resume = false)
        val after = final.stat()
        if (before != after || done != after.size || sum.sum?.trim() != checksum.result()) {
            throw FileChanged()
        }
    }

    private suspend fun listing(
        operation: String,
        folder: ByteString,
        limit: Int,
        pattern: String?,
        sort: Boolean,
    ): Listing {
        val arguments = mutableListOf((limit + 1).toString())
        if (pattern != null) arguments += pattern.encodeUtf8().base64()
        var answer = ask(operation, folder, *arguments.toTypedArray())
        var entries = answer.entries
        if (entries == null) {
            answer = ask(operation, folder, *arguments.toTypedArray())
            entries = answer.entries ?: throw IOException("File listing numbers changed")
        }
        val more = entries.size > limit
        val selected = entries.take(limit)
        val realFolder = if (operation == "ls") answer.path ?: throw IOException("File listing has no folder") else folder
        val ordered = if (sort) selected.sortedWith(
            compareBy<FileEntry> { if (it.kind == FileKind.Folder) 0 else 1 }
                .thenBy { it.text.lowercase(Locale.ROOT) }
                .thenBy { it.name },
        ) else selected
        return Listing(realFolder, ordered, more)
    }

    private suspend fun ask(
        operation: String,
        path: ByteString,
        vararg arguments: String,
        resume: Boolean = true,
    ): FileAnswer {
        val answer = request(resume) { it.ask(operation, path, *arguments) }
        if (answer.end != FileEnd.Ok) throw FileFailure(answer.end, answer.detail)
        return answer
    }

    private suspend fun <T> request(
        resume: Boolean = true,
        block: suspend (FileSession) -> T,
    ): T {
        // A close invalidates requests using the old session, but not later ones.
        val version = closeVersion
        var retried = false
        while (true) {
            if (version != closeVersion) throw IOException("File session is closed")
            val session = session(resume)
            val hadAnswer = answeredSession === session
            try {
                val result = block(session)
                if (version != closeVersion) throw IOException("File session is closed")
                if (current === session) answeredSession = session
                return result
            } catch (e: IOException) {
                if (version != closeVersion) throw e
                if (e is FilesUnavailable || !resume || retried) throw e
                if (current !== session) {
                    // Another request already replaced the lost session.
                    retried = true
                    continue
                }
                if (!hadAnswer) throw e
                session.close()
                session(resume)
                retried = true
            }
        }
    }

    private fun session(resume: Boolean): FileSession {
        val existing = current
        if (existing != null && !existing.closed) return existing
        if (!resume) throw IOException("File session is closed")
        val created = open()
        current = created
        answeredSession = null
        return created
    }
}

internal fun ByteString.child(name: ByteString): ByteString {
    val separator = if (this == "/".encodeUtf8()) ByteArray(0) else byteArrayOf('/'.code.toByte())
    return (toByteArray() + separator + name.toByteArray()).toByteString()
}

internal fun ByteString.parent(): ByteString? {
    if (this == "/".encodeUtf8()) return null
    val bytes = toByteArray()
    val slash = bytes.indexOfLast { it == '/'.code.toByte() }
    if (slash < 0) return ByteArray(0).toByteString()
    if (slash == 0) return "/".encodeUtf8()
    return bytes.copyOfRange(0, slash).toByteString()
}

private fun FileAnswer.stat(): FileStat {
    val entry = entries?.singleOrNull() ?: throw IOException("File answer has no single entry")
    return if (entry.link) target ?: throw IOException("File link has no target") else FileStat(entry.size, entry.modified)
}
