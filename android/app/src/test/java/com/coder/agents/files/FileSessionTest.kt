package com.coder.agents.files

import com.coder.agents.testAccount
import com.coder.agents.testSession
import com.coder.agents.terminal.PtyRoute
import com.coder.agents.terminal.TerminalSize
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.workspaces.BuildRequests
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FileSessionTest {
    private val nonce = "0123456789abcdef"
    private val workspace = "11111111-1111-4111-8111-111111111111"
    private val agent = "22222222-2222-4222-8222-222222222222"
    private val fixture = JSONObject(javaClass.getResourceAsStream("/contracts/workspace-files.json")!!
        .bufferedReader().use { it.readText() })

    private class FakeSocket : WebSocket.Factory {
        val requests = mutableListOf<Request>()
        val sent = mutableListOf<JSONObject>()
        var listener: WebSocketListener? = null
        var socket: WebSocket? = null
        var cancellations = 0

        override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
            requests += request
            this.listener = listener
            val created = object : WebSocket {
                override fun request() = request
                override fun queueSize() = 0L
                override fun send(text: String) = error("Input goes out as binary frames")
                override fun send(bytes: ByteString): Boolean {
                    sent += JSONObject(bytes.utf8())
                    return true
                }
                override fun close(code: Int, reason: String?) = true
                override fun cancel() {
                    cancellations++
                }
            }
            socket = created
            return created
        }

        fun open() {
            listener!!.onOpen(socket!!, Response.Builder().request(requests.last()).protocol(Protocol.HTTP_1_1)
                .code(101).message("").build())
        }

        fun bytes(value: String) = listener!!.onMessage(socket!!, value.encodeUtf8())
        fun bytes(value: ByteString) = listener!!.onMessage(socket!!, value)
        fun close(code: Int) = listener!!.onClosing(socket!!, code, "")
        fun lose() = listener!!.onFailure(socket!!, IOException("lost"), null)
        fun data() = sent.map { it.getString("data") }
    }

    private fun session(socket: FakeSocket, scope: CoroutineScope, script: String = "script"): FileSession {
        val bytes = script.encodeUtf8()
        val target = TerminalTarget(workspace, agent, "token", fileCommand(nonce, bytes.size), buffered = true)
        val route = PtyRoute(testSession(ownThread = true) { throw IOException() }, target, "visit", socket, null)
        return FileSession(route, bytes, nonce, scope)
    }

    private suspend fun TestScope.startReady(session: FileSession, socket: FakeSocket): FileHost {
        val starting = async { session.start() }
        runCurrent()
        assertEquals(1, socket.requests.size)
        socket.open()
        runCurrent()
        val load = fixture.getString("load")
        socket.bytes("startup noise\r\n" + load.take(4))
        runCurrent()
        assertTrue(socket.data().isEmpty())
        socket.bytes(load.drop(4) + "\r\n")
        runCurrent()
        socket.bytes(fixture.getJSONObject("ready").getString("line") + "\n")
        runCurrent()
        return starting.await()
    }

    @Test fun `command nonce and buffered URL match the contract`() = runTest {
        val script = "abc".encodeUtf8()
        val command = fixture.getString("command")
            .replace("{nonce}", nonce).replace("{length}", script.size.toString())
        assertEquals(command, fileCommand(nonce, script.size))
        assertTrue(newFileNonce().matches(Regex("[0-9a-f]{16}")))

        val socket = FakeSocket()
        val files = session(socket, this)
        val starting = async { files.start() }
        runCurrent()
        val url = socket.requests.single().url
        assertEquals("buffered", url.queryParameter("backend_type"))
        assertEquals("24", url.queryParameter("height"))
        assertEquals("80", url.queryParameter("width"))
        val normal = BuildRequests(testAccount().origin).terminal(
            TerminalTarget(workspace, agent, "token"), "visit", TerminalSize(24, 80))
        assertNull(normal.queryParameter("backend_type"))
        starting.cancel()
        files.close()
        starting.join()
    }

    @Test fun `every fixture case uses one session and preserves the answer`() = runTest {
        val socket = FakeSocket()
        val files = session(socket, this)
        val host = startReady(files, socket)
        assertEquals("/root", host.home.utf8())
        assertEquals("/work/app", host.folder.utf8())
        assertEquals(false, host.blocked)
        socket.sent.clear()

        val cases = fixture.getJSONArray("cases")
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val fields = case.getString("request").split(" ")
            val path = fields[2].decodeBase64()!!
            val data = if (case.has("data")) case.getString("data").encodeUtf8() else null
            val asking = async {
                files.ask(fields[1], path, *fields.drop(3).toTypedArray(), data = data)
            }
            runCurrent()
            assertEquals(case.getString("case"), case.getString("request") + "\n", socket.data().last())

            val answers = case.getJSONArray("answer")
            val go = (0 until answers.length()).firstOrNull { answers.getString(it).endsWith(" go") } ?: -1
            if (go >= 0) {
                for (line in 0 until go) sendLine(socket, answers.getString(line))
                val before = socket.data().size
                sendLine(socket, answers.getString(go))
                assertEquals(before + 1, socket.data().size)
                assertEquals(case.getString("data"), socket.data().last())
                for (line in go + 1 until answers.length()) sendLine(socket, answers.getString(line))
            } else {
                for (line in 0 until answers.length()) sendLine(socket, answers.getString(line))
            }
            assertResult(case.getString("case"), asking.await(), case.getJSONObject("result"))
        }
        files.close()
    }

    @Test fun `script waits for load and is sent in bounded frames`() = runTest {
        val script = "x".repeat(5000)
        val socket = FakeSocket()
        val files = session(socket, this, script)
        val starting = async { files.start() }
        runCurrent()
        socket.open()
        runCurrent()
        assertTrue(socket.data().isEmpty())
        socket.bytes(fixture.getString("load") + "\n")
        runCurrent()
        assertEquals(script, socket.data().joinToString(""))
        assertTrue(socket.data().all { it.length <= 4096 })
        socket.bytes(fixture.getJSONObject("ready").getString("line") + "\n")
        runCurrent()
        starting.await()
        files.close()
    }

    @Test fun `missing tool and early closes have distinct failures`() = runTest {
        for ((line, code, unavailable) in listOf(
            Triple(fixture.getJSONObject("missing").getString("line"), null, true),
            Triple(null, 4000, true),
            Triple(null, 1000, false),
        )) {
            val socket = FakeSocket()
            val files = session(socket, this)
            val starting = async {
                try {
                    files.start()
                    null
                } catch (e: Throwable) {
                    e
                }
            }
            runCurrent()
            socket.open()
            runCurrent()
            if (line != null) socket.bytes(line + "\n") else socket.close(code!!)
            runCurrent()
            val failure = starting.await()
            assertTrue(failure is IOException)
            assertEquals(unavailable, failure is FilesUnavailable)
            if (failure is FilesUnavailable && line != null) {
                assertEquals(fixture.getJSONObject("missing").getString("tool"), failure.tool)
            }
            if (failure is FilesUnavailable && line == null) assertNull(failure.tool)
            assertTrue(files.closed)
        }
    }

    @Test fun `thirty seconds without ready closes the session`() = runTest {
        val socket = FakeSocket()
        val files = session(socket, this)
        val starting = async {
            try {
                files.start()
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        socket.open()
        runCurrent()
        testScheduler.advanceTimeBy(30_001)
        runCurrent()
        val failure = starting.await()
        assertTrue(failure is IOException)
        assertTrue(files.closed)
    }

    @Test fun `close quits an idle session once`() = runTest {
        val socket = FakeSocket()
        val files = session(socket, this)
        startReady(files, socket)
        socket.sent.clear()
        files.close()
        assertEquals(listOf("q quit\n"), socket.data())
        assertEquals(1, socket.cancellations)
        files.close()
        assertEquals(listOf("q quit\n"), socket.data())
        assertEquals(1, socket.cancellations)
    }

    @Test fun `a long answer line survives many frames`() = runTest {
        val socket = FakeSocket()
        val files = session(socket, this)
        startReady(files, socket)
        socket.sent.clear()
        val asking = async { files.ask("read", "/tmp".encodeUtf8(), "1", "0") }
        runCurrent()
        val payload = ByteArray(300_000) { (it % 251).toByte() }.toByteString()
        val line = "$nonce-1 data ${payload.base64()}\n".encodeUtf8().toByteArray()
        var offset = 0
        while (offset < line.size) {
            val end = minOf(offset + 4096, line.size)
            socket.bytes(line.copyOfRange(offset, end).toByteString())
            runCurrent()
            offset = end
        }
        socket.bytes("$nonce-1 end ok \n")
        runCurrent()
        assertEquals(payload, asking.await().data)
        files.close()
    }

    @Test fun `a second caller waits for the first end`() = runTest {
        val socket = FakeSocket()
        val files = session(socket, this)
        startReady(files, socket)
        socket.sent.clear()
        val first = async { files.ask("ls", "/work".encodeUtf8(), "5001") }
        runCurrent()
        val second = async { files.ask("sum", "/work".encodeUtf8()) }
        runCurrent()
        assertEquals(listOf("$nonce-1 ls L3dvcms= 5001\n"), socket.data())
        socket.bytes("$nonce-1 end ok \n")
        runCurrent()
        assertEquals(listOf("$nonce-1 ls L3dvcms= 5001\n", "$nonce-2 sum L3dvcms=\n"), socket.data())
        socket.bytes("$nonce-2 end ok \n")
        runCurrent()
        assertEquals(FileEnd.Ok, first.await().end)
        assertEquals(FileEnd.Ok, second.await().end)
        files.close()
    }

    @Test fun `cancellation and connection loss close later requests`() = runTest {
        for (cancel in listOf(true, false)) {
            val socket = FakeSocket()
            val files = session(socket, this)
            startReady(files, socket)
            val asking = async {
                try {
                    files.ask("read", "/work/app/README.md".encodeUtf8(), "10", "0")
                    null
                } catch (e: IOException) {
                    e
                }
            }
            runCurrent()
            if (cancel) {
                asking.cancel()
                runCurrent()
                asking.join()
            } else {
                socket.lose()
                runCurrent()
                assertTrue(asking.await() is IOException)
            }
            assertTrue(files.closed)
            val next = async {
                try {
                    files.ask("sum", "/work/app/README.md".encodeUtf8())
                    null
                } catch (e: Throwable) {
                    e
                }
            }
            runCurrent()
            val failure = next.await()
            assertTrue(failure is IOException)
        }
    }

    private fun TestScope.sendLine(socket: FakeSocket, line: String) {
        val middle = line.length / 2
        socket.bytes(line.take(middle))
        runCurrent()
        socket.bytes(line.drop(middle) + "\n")
        runCurrent()
    }

    private fun assertResult(case: String, answer: FileAnswer, result: JSONObject) {
        assertEquals(case, FileEnd.fromWord(result.getString("end")), answer.end)
        if (result.has("path")) assertEquals(result.getString("path").encodeUtf8(), answer.path)
        if (result.has("text")) assertEquals(result.getString("text").encodeUtf8(), answer.data)
        if (result.has("count")) assertEquals(result.getInt("count"), answer.count)
        if (result.has("sum")) assertEquals(result.getString("sum"), answer.sum)
        if (result.has("target")) {
            val target = result.getJSONObject("target")
            assertEquals(FileStat(target.getLong("size"), target.getLong("modified")), answer.target)
        }
        val expected = result.optJSONArray("entries")
        if (expected == null) {
            assertNull(case, answer.entries)
        } else {
            val entries = ArrayList<FileEntry>(expected.length())
            for (index in 0 until expected.length()) {
                val row = expected.getJSONObject(index)
                entries += FileEntry(
                    row.getString("bytes").decodeBase64()!!,
                    when (row.getString("kind")) {
                        "folder" -> FileKind.Folder
                        "file" -> FileKind.File
                        else -> FileKind.Other
                    },
                    row.getBoolean("link"), row.getLong("size"), row.getLong("modified"),
                )
            }
            assertEquals(case, entries, answer.entries)
        }
    }
}
