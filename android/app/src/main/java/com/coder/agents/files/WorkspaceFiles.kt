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

private const val LIST_LIMIT = 5_000
private const val FIND_LIMIT = 500
private const val READ_BLOCK = 262_144

internal data class Listing(val folder: ByteString, val entries: List<FileEntry>, val more: Boolean)

internal class FileTooLarge(val size: Long) : IOException()
internal class FileChanged : IOException()

internal class WorkspaceFiles(private val open: () -> FileSession) {
    private var current: FileSession? = null
    private var answered = false

    fun close() {
        current?.close()
        current = null
        answered = false
    }

    suspend fun host(): FileHost = request { it.start() }

    suspend fun list(folder: ByteString): Listing = listing("ls", folder, LIST_LIMIT, null, sort = true)

    suspend fun find(folder: ByteString, text: String): Listing {
        val escaped = buildString {
            for (char in text) {
                if (char == '*' || char == '?' || char == '[' || char == '\\') append('\\')
                append(char)
            }
        }
        return listing("find", folder, FIND_LIMIT, "*$escaped*", sort = false)
    }

    suspend fun read(path: ByteString, limit: Int): ByteArray {
        val initial = ask("at", path)
        val size = initial.stat().size
        if (size > limit.toLong()) throw FileTooLarge(size)

        val output = ByteArrayOutputStream()
        var done = 0L
        var block = 0L
        while (true) {
            val answer = ask("read", path, READ_BLOCK.toString(), block.toString())
            val data = answer.data ?: throw IOException("File read returned no data")
            if (data.size > 0) {
                done += data.size
                if (done > limit.toLong()) throw FileTooLarge(done)
                output.write(data.toByteArray())
            }
            if (data.size < READ_BLOCK) break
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
        var blocks = 0
        while (true) {
            // Once a block has been written, a new session cannot safely continue it.
            val firstBlock = blocks == 0
            val answer = ask(
                "read", path, READ_BLOCK.toString(), block.toString(),
                retry = firstBlock, reopen = firstBlock,
            )
            val data = answer.data ?: throw IOException("File read returned no data")
            val bytes = data.toByteArray()
            withContext(Dispatchers.IO) { sink.write(bytes) }
            checksum.update(bytes)
            done += bytes.size
            progress(done, before.size)
            blocks++
            if (data.size < READ_BLOCK) break
            block++
        }

        val final = ask("at", path, retry = false, reopen = false)
        val sum = ask("sum", path, retry = false, reopen = false)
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
        retry: Boolean = true,
        reopen: Boolean = true,
    ): FileAnswer {
        val answer = request(retry, reopen) { it.ask(operation, path, *arguments) }
        if (answer.end != FileEnd.Ok) throw FileFailure(answer.end, answer.detail)
        return answer
    }

    private suspend fun <T> request(
        retry: Boolean = true,
        reopen: Boolean = true,
        block: suspend (FileSession) -> T,
    ): T {
        var replaced = false
        while (true) {
            val session = session(reopen)
            val hadAnswer = answered
            try {
                val result = block(session)
                answered = true
                return result
            } catch (e: IOException) {
                if (e is FilesUnavailable || !retry || !reopen || replaced || !hadAnswer) throw e
                session.close()
                val replacement = open()
                current = replacement
                answered = false
                replaced = true
            }
        }
    }

    private fun session(reopen: Boolean): FileSession {
        val existing = current
        if (existing != null && !existing.closed) return existing
        if (!reopen) throw IOException("File session is closed")
        val created = open()
        current = created
        answered = false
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
