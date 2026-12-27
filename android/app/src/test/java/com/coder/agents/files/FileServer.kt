package com.coder.agents.files

import com.coder.agents.testSession
import com.coder.agents.terminal.PtyRoute
import com.coder.agents.terminal.TerminalTarget
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import okio.Buffer
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8

internal class FileServer(private val scope: CoroutineScope) {
    val sockets = mutableListOf<FakeFileSocket>()
    var startupMissing = false
    var onRequest: (FakeFileSocket, String) -> List<String> = { _, _ -> emptyList() }

    fun open(): FileSession {
        val socket = FakeFileSocket()
        sockets += socket
        socket.onCreate = {
            it.open()
            if (startupMissing) {
                it.bytes("$nonce missing stat\n")
            } else {
                it.bytes("$nonce load\n")
                val home = "/root".encodeUtf8().base64()
                val folder = "/work/app".encodeUtf8().base64()
                val blocked = "false".encodeUtf8().base64()
                it.bytes("$nonce ready $home $folder $blocked\n")
            }
        }
        socket.onSend = { input ->
            val line = input.getString("data")
            if (line.startsWith("$nonce-")) {
                for (response in onRequest(socket, line)) {
                    if (response == "LOSE") socket.lose() else socket.bytes(response + "\n")
                }
            }
        }
        val script = "script".encodeUtf8()
        val target = TerminalTarget(workspace, agent, "token", fileCommand(nonce, script.size), buffered = true)
        val route = PtyRoute(testSession(ownThread = true) { throw IOException() }, "visit", socket, null)
        return FileSession(route, target, script, nonce, scope)
    }

    companion object {
        private const val nonce = "0123456789abcdef"
        private const val workspace = "11111111-1111-4111-8111-111111111111"
        private const val agent = "22222222-2222-4222-8222-222222222222"
    }
}

internal fun entry(
    name: String,
    kind: FileKind = FileKind.File,
    link: Boolean = false,
    size: Long = 0,
    modified: Long = 1,
) = FileEntry(name.encodeUtf8(), kind, link, size, modified)

internal fun fields(request: String) = request.trim().split(' ')

internal fun end(id: String, value: FileEnd = FileEnd.Ok, detail: String = "") =
    "$id end ${value.name.lowercase()} ${detail.encodeUtf8().base64()}"

internal fun names(entries: List<FileEntry>, absolute: Boolean): String {
    val buffer = Buffer()
    for (entry in entries) {
        if (!absolute) buffer.write("./".encodeUtf8())
        buffer.write(entry.name)
        buffer.writeByte(0)
    }
    return buffer.readByteString().base64()
}

internal fun stats(entries: List<FileEntry>): String {
    val buffer = Buffer()
    for (entry in entries) buffer.writeUtf8("81a4 ${entry.size} ${entry.modified}\n")
    return buffer.readByteString().base64()
}

internal fun kinds(entries: List<FileEntry>, mismatch: Boolean = false): String {
    val value = entries.joinToString("") { entry ->
        when (entry.kind) {
            FileKind.Folder -> if (entry.link) "D" else "d"
            FileKind.File -> if (entry.link) "F" else "f"
            FileKind.Other -> if (entry.link) "O" else "o"
        }
    }
    return if (mismatch) value.dropLast(1) else value
}

internal fun listingResponse(
    request: String,
    entries: List<FileEntry>,
    pwd: String? = "/real",
    mismatch: Boolean = false,
    absolute: Boolean = false,
    end: FileEnd = FileEnd.Ok,
    detail: String = "",
): List<String> {
    val id = fields(request)[0]
    val lines = mutableListOf<String>()
    if (pwd != null) lines += "$id pwd ${pwd.encodeUtf8().base64()}"
    if (end == FileEnd.Ok) {
        lines += "$id names ${names(entries, absolute)}"
        lines += "$id kinds ${kinds(entries, mismatch)}"
        lines += "$id stats ${stats(entries)}"
    }
    lines += end(id, end, detail)
    return lines
}

internal fun atResponse(
    request: String,
    size: Long,
    modified: Long = 1,
    link: Boolean = false,
    targetSize: Long? = null,
    targetModified: Long = modified,
): List<String> {
    val id = fields(request)[0]
    val filePath = fields(request)[2].decodeBase64()!!
    val entry = FileEntry(filePath, FileKind.File, link, size, modified)
    val lines = listingResponse(request, listOf(entry), pwd = null, absolute = true).toMutableList()
    if (targetSize != null) {
        val target = FileEntry(filePath, FileKind.File, false, targetSize, targetModified)
        lines.add(lines.lastIndex, "$id target ${stats(listOf(target))}")
    }
    return lines
}

internal fun readResponse(request: String, data: ByteString): List<String> {
    val id = fields(request)[0]
    return listOf("$id data ${data.base64()}", end(id))
}

internal fun sumResponse(request: String, sum: String): List<String> {
    val id = fields(request)[0]
    return listOf("$id sum $sum", end(id))
}
