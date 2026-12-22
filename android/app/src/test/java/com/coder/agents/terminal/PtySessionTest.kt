package com.coder.agents.terminal

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
    private val output = StringBuilder()

    private fun session(size: TerminalSize?): PtySession {
        val client = OkHttpClient.Builder().addInterceptor { throw IOException() }.build()
        val account = Account(origin, "client", origin, origin, "user", "demo", Tokens("access", "refresh"))
        return PtySession(Session(account, OAuth(client)) {}, target, "visit", pty, size) { output.append(it.decodeToString()) }
    }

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
    }
}
