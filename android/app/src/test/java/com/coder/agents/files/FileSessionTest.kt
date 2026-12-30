package com.coder.agents.files

import com.coder.agents.answer
import com.coder.agents.testAccount
import com.coder.agents.testSession
import com.coder.agents.terminal.PtyRoute
import com.coder.agents.terminal.TerminalSize
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.WorkspaceProxies
import java.io.IOException
import kotlin.time.TestTimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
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

    private fun session(
        socket: FakeFileSocket,
        scope: CoroutineScope,
        script: String = "script",
        sharedRoute: PtyRoute? = null,
    ): FileSession {
        val bytes = script.encodeUtf8()
        val target = TerminalTarget(workspace, agent, "token", fileCommand(nonce, bytes.size), buffered = true)
        val route = sharedRoute ?: PtyRoute(
            testSession(ownThread = true) { throw IOException() }, "visit", socket, null)
        return FileSession(route, target, bytes, nonce, scope)
    }

    private suspend fun TestScope.startReady(session: FileSession, socket: FakeFileSocket): FileHost {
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

        val socket = FakeFileSocket()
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
        val socket = FakeFileSocket()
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
        val socket = FakeFileSocket()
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
            val socket = FakeFileSocket()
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
        val socket = FakeFileSocket()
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

    @Test fun `close quits idle sessions once and cancels only a stuck connection`() = runTest {
        val firstSocket = FakeFileSocket()
        val first = session(firstSocket, this)
        startReady(first, firstSocket)
        firstSocket.sent.clear()
        first.close()
        assertEquals(listOf("q quit\n"), firstSocket.data())
        assertEquals(0, firstSocket.cancellations)
        first.close()
        assertEquals(listOf("q quit\n"), firstSocket.data())
        assertEquals(0, firstSocket.cancellations)

        firstSocket.close(4000)
        runCurrent()
        assertEquals(1, firstSocket.cancellations)

        val secondSocket = FakeFileSocket()
        val second = session(secondSocket, this)
        startReady(second, secondSocket)
        secondSocket.sent.clear()
        second.close()
        assertEquals(listOf("q quit\n"), secondSocket.data())
        testScheduler.advanceTimeBy(1_999)
        runCurrent()
        assertEquals(0, secondSocket.cancellations)
        testScheduler.advanceTimeBy(1)
        runCurrent()
        assertEquals(1, secondSocket.cancellations)
        assertEquals(1, firstSocket.cancellations)
        second.close()
        assertEquals(listOf("q quit\n"), secondSocket.data())
        assertEquals(1, secondSocket.cancellations)
    }

    @Test fun `close during an open request cancels at once without quitting`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        socket.sent.clear()
        val asking = async {
            try {
                files.ask("read", "/tmp".encodeUtf8(), "1", "0")
                null
            } catch (e: IOException) {
                e
            }
        }
        runCurrent()
        val request = socket.data().single()
        files.close()
        assertEquals(1, socket.cancellations)
        assertEquals(listOf(request), socket.data())
        assertTrue(files.closed)
        runCurrent()
        assertTrue(asking.await() is IOException)
    }

    @Test fun `a rejected input closes the session`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        socket.acceptInput = false
        val asking = async {
            try {
                files.ask("sum", "/tmp".encodeUtf8())
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        assertTrue(asking.await() is IOException)
        assertTrue(files.closed)
    }

    @Test fun `a caller timeout remains a timeout cancellation`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        val starting = async {
            try {
                withTimeout(100) { files.start() }
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        testScheduler.advanceTimeBy(100)
        runCurrent()
        assertTrue(starting.await() is TimeoutCancellationException)
        assertTrue(files.closed)
    }

    @Test fun `a long answer line survives many frames`() = runTest {
        val socket = FakeFileSocket()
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

    @Test fun `an incomplete line over four mebibytes fails a running request`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        val asking = async {
            try {
                files.ask("read", "/tmp".encodeUtf8(), "1", "0")
                null
            } catch (e: IOException) {
                e
            }
        }
        runCurrent()
        val frame = ByteArray(64 * 1024) { 'x'.code.toByte() }.toByteString()
        repeat(65) {
            socket.bytes(frame)
            runCurrent()
        }
        runCurrent()
        assertTrue(socket.cancellations > 0)
        assertTrue(asking.await() is IOException)
        assertTrue(files.closed)
    }

    @Test fun `an incomplete line over four mebibytes fails startup`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        val starting = async {
            try {
                files.start()
                null
            } catch (e: IOException) {
                e
            }
        }
        runCurrent()
        socket.open()
        runCurrent()
        val frame = ByteArray(64 * 1024) { 'x'.code.toByte() }.toByteString()
        repeat(65) {
            socket.bytes(frame)
            runCurrent()
        }
        runCurrent()
        assertTrue(socket.cancellations > 0)
        assertTrue(starting.await() is IOException)
        assertTrue(files.closed)
    }

    @Test fun `an answer over eight mebibytes of values ends the request`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        val asking = async {
            try {
                files.ask("ls", "/work".encodeUtf8())
                null
            } catch (e: IOException) {
                e
            }
        }
        runCurrent()
        val value = "x".repeat(85 * 1024)
        val lines = buildString {
            repeat(100) { index -> append("$nonce-1 key$index $value\n") }
        }
        socket.bytes(lines)
        runCurrent()
        assertTrue(socket.cancellations > 0)
        assertTrue(asking.await() is IOException)
        assertTrue(files.closed)
    }

    @Test fun `an answer with too many fields ends the request`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        val asking = async {
            try {
                files.ask("ls", "/work".encodeUtf8())
                null
            } catch (e: IOException) {
                e
            }
        }
        runCurrent()
        val lines = buildString {
            repeat(101) { index -> append("$nonce-1 key$index\n") }
        }
        socket.bytes(lines)
        runCurrent()
        assertTrue(socket.cancellations > 0)
        assertTrue(asking.await() is IOException)
        assertTrue(files.closed)
    }

    @Test fun `an answer with one hundred fields still arrives`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        val asking = async { files.ask("ls", "/work".encodeUtf8()) }
        runCurrent()
        val lines = buildString {
            repeat(100) { index -> append("$nonce-1 key$index\n") }
            append("$nonce-1 end ok \n")
        }
        socket.bytes(lines)
        runCurrent()
        assertEquals(FileEnd.Ok, asking.await().end)
        files.close()
    }

    @Test fun `an answer line of three mebibytes still arrives`() = runTest {
        val socket = FakeFileSocket()
        val files = session(socket, this)
        startReady(files, socket)
        val asking = async { files.ask("sum", "/work".encodeUtf8()) }
        runCurrent()
        val value = "x".repeat(3 * 1024 * 1024)
        socket.bytes("$nonce-1 sum $value\n")
        socket.bytes("$nonce-1 end ok \n")
        runCurrent()
        assertEquals(value, asking.await().sum)
        files.close()
    }

    @Test fun `a second caller waits for the first end`() = runTest {
        val socket = FakeFileSocket()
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
            val socket = FakeFileSocket()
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

    @Test fun `file and change factories share one route`() = runTest {
        val deployment = testSession(ownThread = true) { request ->
            when (request.url.encodedPath) {
                "/api/v2/regions" -> answer(request, 200, """{"regions":[{"id":"p","name":"primary","healthy":true,"path_app_url":"https://coder.example.com"},
                    {"id":"t","name":"tokyo","healthy":true,"path_app_url":"https://tokyo.example.com:8443"}]}""")
                "/api/v2/applications/reconnecting-pty-signed-token" ->
                    answer(request, 200, """{"signed_token":"signed"}""")
                else -> throw IOException()
            }
        }
        val saved = """{"id":"t","auto":false}"""
        val proxies = WorkspaceProxies(deployment, { saved }, clock = TestTimeSource()) { 1.0 }
        proxies.refetchIfStale()
        val socket = FakeFileSocket()
        val route = PtyRoute(deployment, "visit", socket, proxies)
        val read: (String) -> ByteArray = { "script".encodeToByteArray() }
        val files = workspaceFiles(deployment, workspace, agent, this, read, route)
        val changes = workspaceChanges(deployment, workspace, agent, this, read, route)

        val first = async {
            try {
                files.host()
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        assertEquals("tokyo.example.com", socket.requests.last().url.host)
        socket.lose()
        runCurrent()
        assertTrue(first.await() is IOException)
        assertEquals(1, route.failures)

        val second = async {
            try {
                changes.count("/work/app".encodeUtf8(), "file".encodeUtf8(), 1)
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        assertEquals("tokyo.example.com", socket.requests.last().url.host)
        socket.lose()
        runCurrent()
        assertTrue(second.await() is IOException)
        assertEquals(2, route.failures)
        files.close()
        changes.close()
    }

    @Test fun `a shared route keeps proxy failures across file sessions`() = runTest {
        val deployment = testSession(ownThread = true) { request ->
            when (request.url.encodedPath) {
                "/api/v2/regions" -> answer(request, 200, """{"regions":[{"id":"p","name":"primary","healthy":true,"path_app_url":"https://coder.example.com"},
                    {"id":"t","name":"tokyo","healthy":true,"path_app_url":"https://tokyo.example.com:8443"}]}""")
                "/api/v2/applications/reconnecting-pty-signed-token" ->
                    answer(request, 200, """{"signed_token":"signed"}""")
                else -> throw IOException()
            }
        }
        val saved = """{"id":"t","auto":false}"""
        val proxies = WorkspaceProxies(deployment, { saved }, clock = TestTimeSource()) { 1.0 }
        proxies.refetchIfStale()
        val socket = FakeFileSocket()
        val route = PtyRoute(deployment, "visit", socket, proxies)

        val first = session(socket, this, sharedRoute = route)
        val firstStarting = async {
            try {
                first.start()
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        assertEquals("tokyo.example.com", socket.requests.last().url.host)
        socket.lose()
        runCurrent()
        assertTrue(firstStarting.await() is IOException)
        assertEquals(1, route.failures)

        val second = session(socket, this, sharedRoute = route)
        val secondStarting = async {
            try {
                second.start()
                null
            } catch (e: Throwable) {
                e
            }
        }
        runCurrent()
        assertEquals("tokyo.example.com", socket.requests.last().url.host)
        socket.lose()
        runCurrent()
        assertTrue(secondStarting.await() is IOException)
        assertEquals(2, route.failures)

        val third = session(socket, this, sharedRoute = route)
        val thirdStarting = async { third.start() }
        runCurrent()
        val direct = socket.requests.last()
        assertEquals("coder.example.com", direct.url.host)
        assertEquals("Bearer first", direct.header("Authorization"))
        assertNull(direct.url.queryParameter("coder_signed_app_token_23db1dde"))
        thirdStarting.cancel()
        third.close()
        thirdStarting.join()
    }

    private fun TestScope.sendLine(socket: FakeFileSocket, line: String) {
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
