package com.coder.agents.terminal

import com.coder.agents.answer
import com.coder.agents.testSession
import com.coder.agents.workspaces.WorkspaceProxies
import java.io.IOException
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TestTimeSource
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.Buffer
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.connectbot.terminal.TerminalUrl
import org.connectbot.terminal.TerminalUrlSource
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PtySessionTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val workspace = "11111111-1111-4111-8111-111111111111"
    private val agent = "22222222-2222-4222-8222-222222222222"
    private val target = TerminalTarget(workspace, agent, "token", "htop -d 5")

    private class Pty : WebSocket.Factory {
        val requests = mutableListOf<Request>()
        val sent = mutableListOf<JSONObject>()
        lateinit var listener: WebSocketListener
        lateinit var socket: WebSocket

        override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
            requests.add(request)
            this.listener = listener
            socket = object : WebSocket {
                override fun request() = request
                override fun queueSize() = 0L
                override fun send(text: String) = error("Input goes out as binary frames")
                override fun send(bytes: ByteString) = sent.add(JSONObject(bytes.utf8()))
                override fun close(code: Int, reason: String?) = true
                override fun cancel() = Unit
            }
            return socket
        }

        fun open() = listener.onOpen(socket, Response.Builder().request(requests.last()).protocol(Protocol.HTTP_1_1)
            .code(101).message("").build())
        fun lose() = listener.onFailure(socket, IOException(), null)
    }

    private val pty = Pty()
    private val clock = TestTimeSource()
    private val output = StringBuilder()

    private fun session(size: TerminalSize?): PtySession =
        PtySession(testSession(ownThread = true) { throw IOException() }, target, "visit", pty, size) { output.append(it.decodeToString()) }

    private fun sizes() = pty.sent.filter { it.has("height") }.map { it.getInt("height") to it.getInt("width") }
    private fun inputs() = pty.sent.mapNotNull { it.opt("data") }

    private fun TestScope.settle(millis: Long) {
        advanceTimeBy(millis)
        runCurrent()
    }

    @Test fun `connects with the measured size and drops input while disconnected`() = runTest {
        val session = session(TerminalSize(30, 100))
        val job = launch { session.run() }
        runCurrent()
        val url = pty.requests.single().url
        assertEquals("/api/v2/workspaceagents/$agent/pty", url.encodedPath)
        assertEquals(listOf("token", "visit", "30", "100", "htop -d 5"),
            listOf("reconnect", "client_session_id", "height", "width", "command").map(url::queryParameter))
        session.send("early")
        pty.open()
        runCurrent()
        assertEquals(TerminalStatus.Connected, session.status)
        session.send("ls\r")
        pty.listener.onMessage(pty.socket, "hi".encodeUtf8())
        runCurrent()
        assertEquals("hi", output.toString())
        pty.lose()
        runCurrent()
        assertEquals(TerminalStatus.Disconnected, session.status)
        session.send("lost")
        settle(2_000)
        pty.open()
        runCurrent()
        assertEquals(listOf<Any>("ls\r"), inputs())
        assertEquals("the size goes out after every open", listOf(30 to 100, 30 to 100), sizes())
        job.cancel()
    }

    @Test fun `a keyboard animation sends only the size it ends at`() = runTest {
        val session = session(TerminalSize(40, 50))
        val job = launch { session.run() }
        runCurrent()
        pty.open()
        runCurrent()
        for (rows in 39 downTo 20) {
            session.resize(TerminalSize(rows, 50))
            settle(16)
        }
        session.resize(TerminalSize(0, 50))
        settle(200)
        assertEquals(listOf(40 to 50, 20 to 50), sizes())
        job.cancel()
    }

    @Test fun `an unmeasured terminal asks for 24 by 80 and sends no size`() = runTest {
        val session = session(null)
        val job = launch { session.run() }
        settle(400)
        assertEquals(0, pty.requests.size)
        settle(200)
        val url = pty.requests.single().url
        assertEquals("24" to "80", url.queryParameter("height") to url.queryParameter("width"))
        pty.open()
        runCurrent()
        assertEquals(emptyList<Pair<Int, Int>>(), sizes())
        job.cancel()
    }

    @Test fun `retries wait twice as long each time and start over after a connection`() = runTest {
        val job = launch { session(TerminalSize(30, 100)).run() }
        runCurrent()
        for ((index, wait) in listOf(2_000L, 4_000L, 8_000L, 16_000L, 32_000L, 64_000L, 64_000L).withIndex()) {
            pty.lose()
            settle(wait - 1)
            assertEquals(index + 1, pty.requests.size)
            settle(1)
            assertEquals(index + 2, pty.requests.size)
        }
        pty.open()
        runCurrent()
        pty.lose()
        settle(2_000)
        assertEquals(9, pty.requests.size)
        job.cancel()
    }

    // The deployment signs tokens while `signing`. Tokyo is the saved choice.
    private var signing = true
    private val signed = mutableListOf<Request>()
    private var regionRequests = 0

    private suspend fun proxiedSession(prepare: suspend (WorkspaceProxies) -> Unit = { it.refetchIfStale() }): PtySession {
        val session = testSession(ownThread = true) { request ->
            when (request.url.encodedPath) {
                "/api/v2/regions" -> answer(request, 200, """{"regions":[{"id":"p","name":"primary","healthy":true,"path_app_url":"https://coder.example.com"},
                    {"id":"t","name":"tokyo","healthy":true,"path_app_url":"https://tokyo.example.com:8443"}]}""").also { regionRequests++ }
                "/api/v2/applications/reconnecting-pty-signed-token" ->
                    answer(request, if (signing) 200 else 500, """{"signed_token":"signed"}""").also { signed.add(request) }
                else -> throw IOException()
            }
        }
        val saved = """{"id":"t","auto":false}"""
        val proxies = WorkspaceProxies(session, { saved }, clock = clock) { 1.0 }
        prepare(proxies)
        return PtySession(session, target, "visit", pty, TerminalSize(30, 100), proxies) {}
    }

    @Test fun `a workspace proxy gets a signed token instead of the session's`() = runTest {
        val job = launch { proxiedSession().run() }
        runCurrent()
        val request = pty.requests.single()
        assertEquals("https://tokyo.example.com:8443/api/v2/workspaceagents/$agent/pty", request.url.newBuilder().query(null).build().toString())
        assertEquals("signed", request.url.queryParameter("coder_signed_app_token_23db1dde"))
        assertEquals("token", request.url.queryParameter("reconnect"))
        assertNull(request.header("Authorization"))
        val issue = signed.single()
        assertEquals("client_session_id=visit", issue.header("baggage"))
        val body = JSONObject(Buffer().also { issue.body!!.writeTo(it) }.readUtf8())
        assertEquals(agent, body.getString("agentID"))
        assertEquals("ws" + request.url.newBuilder().removeAllQueryParameters("coder_signed_app_token_23db1dde").build().toString().removePrefix("http"),
            body.getString("url"))
        job.cancel()
    }

    @Test fun `the first connection waits for the regions and then uses the saved proxy`() = runTest {
        val job = launch { proxiedSession { assertFalse(it.state.value.loaded) }.run() }
        runCurrent()
        assertEquals("tokyo.example.com", pty.requests.single().url.host)
        assertEquals(1, regionRequests)
        job.cancel()
    }

    @Test fun `two failed proxy handshakes fall back to the deployment until a socket opens`() = runTest {
        val job = launch { proxiedSession().run() }
        runCurrent()
        clock += 15.seconds
        pty.lose()
        runCurrent()
        assertEquals("a failed handshake asks for the regions again", 2, regionRequests)
        settle(2_000)
        pty.lose()
        settle(4_000)
        assertEquals(listOf("tokyo.example.com", "tokyo.example.com", "coder.example.com"), pty.requests.map { it.url.host })
        assertEquals("Bearer first", pty.requests.last().header("Authorization"))
        assertNull(pty.requests.last().url.queryParameter("coder_signed_app_token_23db1dde"))
        pty.open()
        runCurrent()
        pty.lose()
        settle(2_000)
        assertEquals("tokyo.example.com", pty.requests.last().url.host)
        job.cancel()
    }

    @Test fun `without a signed token the terminal connects to the deployment`() = runTest {
        signing = false
        val job = launch { proxiedSession().run() }
        runCurrent()
        assertEquals("coder.example.com", pty.requests.single().url.host)
        assertEquals(1, signed.size)
        job.cancel()
    }

    @Test fun `an exited process ends the session with its code`() = runTest {
        for ((reason, code) in listOf("0" to 0, "130" to 130, "" to null, "signal: killed" to null)) {
            val session = session(TerminalSize(30, 100))
            val job = launch { session.run() }
            runCurrent()
            pty.open()
            pty.listener.onClosing(pty.socket, 4000, reason)
            job.join()
            assertEquals(TerminalStatus.Exited(code), session.status)
        }
        assertEquals("no reconnect", 4, pty.requests.size)
    }

    @Test fun `a dropped connection hides the startup script alerts`() {
        val connected = TerminalStatus.Connected
        assertEquals(TerminalAlert.Disconnected, terminalAlert(TerminalStatus.Disconnected, "start_error", false))
        assertEquals(TerminalAlert.Exited(1), terminalAlert(TerminalStatus.Exited(1), "starting", false))
        assertEquals(TerminalAlert.Starting, terminalAlert(connected, "starting", false))
        assertEquals(TerminalAlert.StartError, terminalAlert(connected, "start_error", false))
        assertEquals(TerminalAlert.Loaded, terminalAlert(connected, "ready", true))
        assertNull(terminalAlert(connected, "ready", false))
    }

    @Test fun `links without a scheme open, other schemes do not`() {
        assertEquals("https://coder.com/docs?a=b", terminalLink("https://coder.com/docs?a=b").toString())
        assertEquals("https://github.com/coder/coder", terminalLink("github.com/coder/coder").toString())
        assertEquals("http://10.0.0.1:3000/app", terminalLink("10.0.0.1:3000/app").toString())
        assertNull(terminalLink("file:///etc/passwd"))
        assertNull(terminalLink("https://user:pass@example.com/docs"))
        assertNull(terminalLink(""))
    }

    @Test fun `only an auto detected terminal address opens without a question`() {
        val url = "https://example.com/docs"
        fun links(vararg sources: TerminalUrlSource) = sources.map { TerminalUrl(url, it) }
        assertTrue(opensTerminalLinkDirectly(url, links(TerminalUrlSource.AutoDetected)))
        assertFalse(opensTerminalLinkDirectly(url, links(TerminalUrlSource.Osc8)))
        assertFalse(opensTerminalLinkDirectly(url, links(TerminalUrlSource.AutoDetected, TerminalUrlSource.Osc8)))
        assertFalse(opensTerminalLinkDirectly(url, emptyList()))
        assertFalse(opensTerminalLinkDirectly(url, links(TerminalUrlSource.AutoDetected).map { it.copy(url = "https://other.example") }))
    }
}
