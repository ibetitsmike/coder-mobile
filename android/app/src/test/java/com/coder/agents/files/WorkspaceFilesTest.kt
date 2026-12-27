package com.coder.agents.files

import com.coder.agents.testSession
import com.coder.agents.terminal.PtyRoute
import com.coder.agents.terminal.TerminalTarget
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okio.Buffer
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class WorkspaceFilesTest {
    private val nonce = "0123456789abcdef"
    private val workspace = "11111111-1111-4111-8111-111111111111"
    private val agent = "22222222-2222-4222-8222-222222222222"
    private val path = "/work/app/file".encodeUtf8()

    private inner class Server(private val scope: CoroutineScope) {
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
    }

    private fun TestScope.settle() {
        repeat(4) { runCurrent() }
    }

    private fun TestScope.capture(block: suspend () -> Unit): Deferred<Throwable?> = async {
        try {
            block()
            null
        } catch (e: Throwable) {
            e
        }
    }

    private fun entry(
        name: String,
        kind: FileKind = FileKind.File,
        link: Boolean = false,
        size: Long = 0,
        modified: Long = 1,
    ) = FileEntry(name.encodeUtf8(), kind, link, size, modified)

    private fun fields(request: String) = request.trim().split(' ')

    private fun end(id: String, value: FileEnd = FileEnd.Ok, detail: String = "") =
        "$id end ${value.name.lowercase()} ${detail.encodeUtf8().base64()}"

    private fun names(entries: List<FileEntry>, absolute: Boolean): String {
        val buffer = Buffer()
        for (entry in entries) {
            if (!absolute) buffer.write("./".encodeUtf8())
            buffer.write(entry.name)
            buffer.writeByte(0)
        }
        return buffer.readByteString().base64()
    }

    private fun stats(entries: List<FileEntry>): String {
        val buffer = Buffer()
        for (entry in entries) buffer.writeUtf8("81a4 ${entry.size} ${entry.modified}\n")
        return buffer.readByteString().base64()
    }

    private fun kinds(entries: List<FileEntry>, mismatch: Boolean = false): String {
        val value = entries.joinToString("") { entry ->
            when (entry.kind) {
                FileKind.Folder -> if (entry.link) "D" else "d"
                FileKind.File -> if (entry.link) "F" else "f"
                FileKind.Other -> if (entry.link) "O" else "o"
            }
        }
        return if (mismatch) value.dropLast(1) else value
    }

    private fun listingResponse(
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

    private fun atResponse(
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

    private fun readResponse(request: String, data: ByteString): List<String> {
        val id = fields(request)[0]
        return listOf("$id data ${data.base64()}", end(id))
    }

    private fun sumResponse(request: String, sum: String): List<String> {
        val id = fields(request)[0]
        return listOf("$id sum $sum", end(id))
    }

    @Test fun `list sorts folders and case insensitive names and uses the real folder`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request -> listingResponse(request, listOf(
            entry("z"), entry("b", FileKind.Folder), entry("A"), entry("a", FileKind.Folder, link = true), entry("B"),
        )) }
        val files = WorkspaceFiles(server::open)
        val result = async { files.list("/work".encodeUtf8()) }
        settle()
        val listing = result.await()
        assertEquals("/real", listing.folder.utf8())
        assertEquals(listOf("a", "b", "A", "B", "z"), listing.entries.map { it.text })
        assertFalse(listing.more)
        assertEquals(1, server.sockets.size)
        files.close()
    }

    @Test fun `list asks for one extra entry and returns at most five thousand`() = runTest {
        val server = Server(this)
        val entries = List(5_001) { index -> entry("n${index.toString().padStart(4, '0')}") }
        server.onRequest = { _, request -> listingResponse(request, entries) }
        val files = WorkspaceFiles(server::open)
        val result = async { files.list(path) }
        settle()
        val listing = result.await()
        assertEquals(5_000, listing.entries.size)
        assertTrue(listing.more)
        assertEquals("5001", fields(server.sockets.single().data().last { it.startsWith("$nonce-") })[3])
        files.close()
    }

    @Test fun `a linked folder reports its real path`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request -> listingResponse(request,
            listOf(entry("source", FileKind.Folder, link = true)), pwd = "/real/source") }
        val files = WorkspaceFiles(server::open)
        val result = async { files.list(path) }
        settle()
        val listing = result.await()
        assertEquals("/real/source", listing.folder.utf8())
        assertTrue(listing.entries.single().link)
        files.close()
    }

    @Test fun `inconsistent listing numbers are asked once more`() = runTest {
        val server = Server(this)
        var calls = 0
        server.onRequest = { _, request ->
            calls++
            listingResponse(request, listOf(entry("a"), entry("b")), mismatch = calls == 1)
        }
        val files = WorkspaceFiles(server::open)
        val result = async { files.list(path) }
        settle()
        assertEquals(listOf("a", "b"), result.await().entries.map { it.text })
        assertEquals(2, calls)
        assertEquals(1, server.sockets.size)
        files.close()
    }

    @Test fun `inconsistent listing numbers twice fail without another session`() = runTest {
        val server = Server(this)
        var calls = 0
        server.onRequest = { _, request ->
            calls++
            listingResponse(request, listOf(entry("a"), entry("b")), mismatch = true)
        }
        val files = WorkspaceFiles(server::open)
        val failure = capture { files.list(path) }
        settle()
        assertTrue(failure.await() is IOException)
        assertEquals(2, calls)
        assertEquals(1, server.sockets.size)
        files.close()
    }

    @Test fun `a denied listing preserves the failure`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request -> listingResponse(request, emptyList(), end = FileEnd.Denied, detail = "no") }
        val files = WorkspaceFiles(server::open)
        val failure = capture { files.list(path) }
        settle()
        val error = failure.await()
        assertTrue(error is FileFailure)
        assertEquals(FileEnd.Denied, (error as FileFailure).end)
        assertEquals("no", error.detail)
        files.close()
    }

    @Test fun `find escapes the pattern and keeps answer order`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request -> listingResponse(request, listOf(entry("z"), entry("a")), pwd = null) }
        val files = WorkspaceFiles(server::open)
        val result = async { files.find(path, "a*b?[c]\\d") }
        settle()
        assertEquals(listOf("z", "a"), result.await().entries.map { it.text })
        val request = server.sockets.single().data().last { it.startsWith("$nonce-") }
        val pattern = fields(request)[4].decodeBase64()!!.utf8()
        assertEquals("*a\\*b\\?\\[c]\\\\d*", pattern)
        assertEquals(path, result.await().folder)
        files.close()
    }

    @Test fun `a lost old session is replaced and the request is repeated once`() = runTest {
        val server = Server(this)
        var calls = 0
        server.onRequest = { socket, request ->
            calls++
            if (calls == 2 && socket === server.sockets[0]) listOf("LOSE")
            else listingResponse(request, listOf(entry("a")))
        }
        val files = WorkspaceFiles(server::open)
        val first = async { files.list(path) }
        settle()
        first.await()
        val second = async { files.list(path) }
        settle()
        second.await()
        assertEquals(2, server.sockets.size)
        assertEquals(3, calls)
        files.close()
    }

    @Test fun `a failure on the replacement session is not repeated`() = runTest {
        val server = Server(this)
        var calls = 0
        server.onRequest = { _, request ->
            calls++
            if (calls >= 2) listOf("LOSE") else listingResponse(request, listOf(entry("a")))
        }
        val files = WorkspaceFiles(server::open)
        val first = async { files.list(path) }
        settle()
        first.await()
        val failure = capture { files.list(path) }
        settle()
        assertTrue(failure.await() is IOException)
        assertEquals(2, server.sockets.size)
        assertEquals(3, calls)
        files.close()
    }

    @Test fun `unavailable tools are not retried`() = runTest {
        val server = Server(this)
        server.startupMissing = true
        val files = WorkspaceFiles(server::open)
        val failure = capture { files.list(path) }
        settle()
        assertTrue(failure.await() is FilesUnavailable)
        assertEquals(1, server.sockets.size)
        files.close()
    }

    @Test fun `cancellation closes the session and the next request opens another`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "find") emptyList() else listingResponse(request, listOf(entry("a")))
        }
        val files = WorkspaceFiles(server::open)
        val finding = async { files.find(path, "a") }
        settle()
        assertEquals(1, server.sockets.size)
        finding.cancel()
        settle()
        finding.join()
        val listing = async { files.list(path) }
        settle()
        listing.await()
        assertEquals(2, server.sockets.size)
        files.close()
    }

    @Test fun `close lets a later request open a new session`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request -> listingResponse(request, listOf(entry("a"))) }
        val files = WorkspaceFiles(server::open)
        val first = async { files.list(path) }
        settle()
        first.await()
        files.close()
        val second = async { files.list(path) }
        settle()
        second.await()
        assertEquals(2, server.sockets.size)
        files.close()
    }

    @Test fun `read accepts the limit and rejects a larger stated size`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> atResponse(request, size = 6)
                "read" -> readResponse(request, "hello\n".encodeUtf8())
                else -> emptyList()
            }
        }
        val files = WorkspaceFiles(server::open)
        val result = async { files.read(path, 6) }
        settle()
        assertTrue("hello\n".encodeUtf8().toByteArray().contentEquals(result.await()))

        val otherServer = Server(this)
        otherServer.onRequest = { _, request ->
            if (fields(request)[1] == "at") atResponse(request, size = 7) else emptyList()
        }
        val other = WorkspaceFiles(otherServer::open)
        val failure = capture { other.read(path, 6) }
        settle()
        val error = failure.await()
        assertTrue(error is FileTooLarge)
        assertEquals(7L, (error as FileTooLarge).size)
        assertEquals(1, otherServer.sockets.single().data().count { it.startsWith("$nonce-") })
        files.close()
        other.close()
    }

    @Test fun `read uses a link target size and stops if more bytes arrive`() = runTest {
        val server = Server(this)
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> atResponse(request, size = 9, link = true, targetSize = 6)
                "read" -> readResponse(request, "hello\n".encodeUtf8())
                else -> emptyList()
            }
        }
        val files = WorkspaceFiles(server::open)
        val result = async { files.read(path, 6) }
        settle()
        assertTrue("hello\n".encodeUtf8().toByteArray().contentEquals(result.await()))

        val otherServer = Server(this)
        otherServer.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> atResponse(request, size = 5)
                "read" -> readResponse(request, "hello\n".encodeUtf8())
                else -> emptyList()
            }
        }
        val other = WorkspaceFiles(otherServer::open)
        val failure = capture { other.read(path, 5) }
        settle()
        assertTrue(failure.await() is FileTooLarge)
        files.close()
        other.close()
    }

    @Test fun `download writes three blocks reports progress and verifies the checksum`() = runTest {
        val blocks = listOf(
            ByteArray(262_144) { (it % 251).toByte() },
            ByteArray(262_144) { (it % 239).toByte() },
            byteArrayOf(1, 2, 3),
        )
        val total = blocks.sumOf { it.size.toLong() }
        val server = Server(this)
        var atCalls = 0
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> {
                    atCalls++
                    atResponse(request, size = total)
                }
                "read" -> readResponse(request, blocks[fields(request)[4].toInt()].toByteString())
                "sum" -> sumResponse(request, Cksum().apply { blocks.forEach { update(it) } }.result())
                else -> emptyList()
            }
        }
        val files = WorkspaceFiles(server::open)
        val output = ByteArrayOutputStream()
        val progress = mutableListOf<Pair<Long, Long>>()
        val result = async { files.download(path, output) { done, all -> progress += done to all } }
        settle()
        result.await()
        assertTrue(blocks.reduce { a, b -> a + b }.contentEquals(output.toByteArray()))
        assertEquals(listOf(262_144L to total, 524_288L to total, total to total), progress)
        assertEquals(listOf("at", "read", "read", "read", "at", "sum"),
            server.sockets.single().data().filter { it.startsWith("$nonce-") }.map { fields(it)[1] })
        assertEquals(2, atCalls)
        files.close()
    }

    @Test fun `download rejects a changed date and a wrong checksum`() = runTest {
        for (changedDate in listOf(true, false)) {
            val server = Server(this)
            var atCalls = 0
            server.onRequest = { _, request ->
                when (fields(request)[1]) {
                    "at" -> {
                        atCalls++
                        atResponse(request, size = 0, modified = if (changedDate && atCalls == 2) 2 else 1)
                    }
                    "read" -> readResponse(request, ByteString.EMPTY)
                    "sum" -> sumResponse(request, if (changedDate) "4294967295 0" else "1 0")
                    else -> emptyList()
                }
            }
            val files = WorkspaceFiles(server::open)
            val failure = capture { files.download(path, ByteArrayOutputStream()) { _, _ -> } }
            settle()
            assertTrue(failure.await() is FileChanged)
            files.close()
        }
    }

    @Test fun `download does not continue from the middle after a lost session`() = runTest {
        val blocks = listOf(ByteArray(262_144) { 1 }, byteArrayOf(2))
        val server = Server(this)
        var reads = 0
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> atResponse(request, size = blocks.sumOf { it.size.toLong() })
                "read" -> {
                    reads++
                    if (reads == 2) listOf("LOSE") else readResponse(request, blocks[0].toByteString())
                }
                else -> emptyList()
            }
        }
        val files = WorkspaceFiles(server::open)
        val failure = capture { files.download(path, ByteArrayOutputStream()) { _, _ -> } }
        settle()
        assertTrue(failure.await() is IOException)
        assertEquals(1, server.sockets.size)
        assertEquals(2, reads)
        files.close()
    }

    @Test fun `child and parent preserve bytes and root paths`() {
        assertEquals("/work/app/file", "/work/app".encodeUtf8().child("file".encodeUtf8()).utf8())
        assertEquals("/file", "/".encodeUtf8().child("file".encodeUtf8()).utf8())
        assertEquals("/work/app", "/work/app/file".encodeUtf8().parent()?.utf8())
        assertEquals("/", "/file".encodeUtf8().parent()?.utf8())
        assertNull("/".encodeUtf8().parent())
        val bytes = byteArrayOf(0xff.toByte()).toByteString()
        assertEquals(bytes, "/".encodeUtf8().child(bytes).let { it.substring(1) })
    }
}
