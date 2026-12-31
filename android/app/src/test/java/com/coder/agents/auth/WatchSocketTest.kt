package com.coder.agents.auth

import com.coder.agents.TestSocket
import com.coder.agents.answer
import com.coder.agents.chats.DeploymentChats
import com.coder.agents.testSession
import java.io.IOException
import java.net.ConnectException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class WatchSocketTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val session = testSession { request ->
        answer(request, 200, """{"access_token":"next","refresh_token":"rotated","token_type":"Bearer"}""")
    }

    @Test fun `a finite log socket drains its messages on normal close without reconnecting`() = runBlocking {
        val received = mutableListOf<String>()
        var connections = 0
        var cancelled = false
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                connections++
                assertEquals("Bearer first", request.header("Authorization"))
                val socket = TestSocket(request) { cancelled = true }
                listener.onOpen(socket, answer(request, 101, ""))
                // From another thread, because a full channel blocks the one that delivers.
                thread {
                    repeat(512) { listener.onMessage(socket, it.toString()) }
                    listener.onClosing(socket, 1000, "")
                }
                return socket
            }
        }
        withTimeout(3000) {
            session.readSocket(origin.resolve("/api/v2/workspacebuilds/build/logs?follow=true&after=-1")!!, sockets) {
                if (received.isEmpty()) delay(50)
                received.add(it)
            }
        }
        assertEquals(List(512) { it.toString() }, received)
        assertEquals(1, connections)
        assertEquals(true, cancelled)
    }

    @Test fun `a bad frame closes the old socket and resumes at the last applied version`() = runTest {
        var version = 7L
        val seen = mutableListOf<String?>()
        val cancelled = mutableListOf<String?>()
        val resumed = CompletableDeferred<Unit>()
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                seen.add(request.url.queryParameter("snapshot_version"))
                val socket = TestSocket(request) { cancelled.add(request.url.queryParameter("snapshot_version")) }
                listener.onOpen(socket, Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(101).message("").build())
                if (seen.size == 1) {
                    listener.onMessage(socket, "11")
                    listener.onMessage(socket, "malformed")
                    listener.onMessage(socket, "15")
                } else resumed.complete(Unit)
                return socket
            }
        }
        val job = launch {
            session.watch({ origin.resolve("/api/v2/chats/c/stream?snapshot_version=$version")!! }, sockets, onOpen = {}) {
                version = it.toLongOrNull() ?: throw IOException()
            }
        }
        withTimeout(4000) { resumed.await() }
        assertEquals(listOf("7"), cancelled)
        job.cancelAndJoin()
        assertEquals(listOf("7", "11"), seen)
    }

    @Test fun `a server that goes silent ends the socket`() {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { server ->
            thread {
                val connection = server.accept()
                val key = connection.getInputStream().bufferedReader().lineSequence().takeWhile { it.isNotEmpty() }
                    .first { it.startsWith("Sec-WebSocket-Key:", ignoreCase = true) }.substringAfter(':').trim()
                val accept = (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encodeUtf8().sha1().base64()
                connection.getOutputStream().write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n" +
                    "Connection: Upgrade\r\nSec-WebSocket-Accept: $accept\r\n\r\n").toByteArray())
            }
            // The app's own interval, a hundred times faster. Without one the socket would stay open.
            val client = coderHttp.newBuilder()
                .pingInterval(coderHttp.pingIntervalMillis / 100L, TimeUnit.MILLISECONDS).build()
            val sockets = object : WebSocket.Factory {
                override fun newWebSocket(request: Request, listener: WebSocketListener) =
                    client.newWebSocket(request.newBuilder().url("http://127.0.0.1:${server.localPort}/").build(), listener)
            }
            var opened = false
            assertThrows(IOException::class.java) {
                runBlocking { withTimeout(5000) { session.readSocket(origin, sockets, onOpen = { opened = true }) {} } }
            }
            assertEquals(true, opened)
        }
    }

    @Test fun `socket rejects other deployments before opening`() {
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking { session.watch({ "https://other.example.com/".toHttpUrl() }, onOpen = {}) {} }
        }
    }

    @Test fun `unauthorized upgrade rotates once then delivers ordered frames and cancels on exit`() = runBlocking {
        val headers = mutableListOf<String?>()
        val cancelled = mutableListOf<String?>()
        val received = mutableListOf<String>()
        val done = CompletableDeferred<Unit>()
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                assertEquals("https://coder.example.com/api/v2/chats/watch", request.url.toString())
                val header = request.header("Authorization")
                headers.add(header)
                val socket = TestSocket(request) { cancelled.add(header) }
                val response = Response.Builder().request(request).protocol(Protocol.HTTP_1_1).message("")
                if (header == "Bearer first") {
                    listener.onFailure(socket, IOException(), response.code(401).build())
                } else {
                    listener.onOpen(socket, response.code(101).build())
                    listener.onMessage(socket, "one")
                    listener.onMessage(socket, "two")
                }
                return socket
            }
        }
        val job = launch {
            session.watch({ origin.resolve("/api/v2/chats/watch")!! }, sockets, onOpen = { received.add("open") }) {
                received.add(it)
                if (it == "two") done.complete(Unit)
            }
        }
        withTimeout(3000) { done.await() }
        job.cancelAndJoin()
        assertEquals(listOf("Bearer first", "Bearer next"), headers)
        assertEquals(headers, cancelled)
        assertEquals(listOf("open", "one", "two"), received)
    }

    @Test fun `launcher refreshes on open and root attention changes but not for the turns of subagents or unrelated events`() = runBlocking {
        val kinds = listOf("created", "deleted", "status_change", "title_change", "action_required",
            "summary_change", "project_change", "diff_status_change")
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                listener.onOpen(socket, Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(101).message("").build())
                val frame = requireNotNull(javaClass.getResourceAsStream("/chat-watch/created.json"))
                    .bufferedReader().use { JSONObject(it.readText()) }
                for (kind in kinds) listener.onMessage(socket, frame.put("kind", kind).toString())
                frame.getJSONObject("chat").put("parent_chat_id", "parent")
                for (kind in kinds) listener.onMessage(socket, frame.put("kind", kind).toString())
                return socket
            }
        }
        val archived = mutableListOf<String>()
        val chats = DeploymentChats(session, { _, _ -> }, sockets) { archived.add(it) }
        val events = mutableListOf<String>()
        val refreshes = mutableListOf<String>()
        val done = CompletableDeferred<Unit>()
        fun record(name: String) {
            events.add(name)
            if (chats.attentionChanges.tryReceive().isSuccess) refreshes.add(name)
            if (events.size == 1 + 2 * kinds.size) done.complete(Unit)
        }
        val job = launch {
            chats.watch(onOpen = { record("open") }, onUpdate = { record(if (it.parentId == null) it.kind else "child:${it.kind}") })
        }
        withTimeout(3000) { done.await() }
        job.cancelAndJoin()
        assertEquals(listOf("open") + kinds + kinds.map { "child:$it" }, events)
        assertEquals(listOf("open", "created", "deleted", "status_change", "title_change", "action_required", "child:action_required"), refreshes)
        assertEquals("a root chat and a child", 2, archived.size)
    }

    @Test fun `launcher refreshes when a subagent starts or stops to wait`() = runBlocking {
        // The chat, its status, and whether that is worth a refresh.
        val steps = listOf(
            Triple("a", "running", false), Triple("a", "requires_action", true), Triple("a", "requires_action", false),
            Triple("a", "running", true), Triple("a", "waiting", false), Triple("a", "error", true),
            // The snapshot knew before the first event that this one waits.
            Triple("known", "running", true),
        )
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                listener.onOpen(socket, Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(101).message("").build())
                val frame = requireNotNull(javaClass.getResourceAsStream("/chat-watch/created.json"))
                    .bufferedReader().use { JSONObject(it.readText()) }.put("kind", "status_change")
                for ((id, status) in steps) {
                    frame.getJSONObject("chat").put("id", id).put("parent_chat_id", "parent").put("status", status)
                    listener.onMessage(socket, frame.toString())
                }
                return socket
            }
        }
        val chats = DeploymentChats(session, { _, _ -> }, sockets, knownWaiting = { it == "known" })
        val refreshed = mutableListOf<Boolean>()
        val done = CompletableDeferred<Unit>()
        val job = launch {
            chats.watch(onOpen = { chats.attentionChanges.tryReceive() }, onUpdate = {
                refreshed.add(chats.attentionChanges.tryReceive().isSuccess)
                if (refreshed.size == steps.size) done.complete(Unit)
            })
        }
        withTimeout(3000) { done.await() }
        job.cancelAndJoin()
        assertEquals(steps.map { it.third }, refreshed)
    }

    @Test fun `a stream that cannot connect means offline`() {
        assertTrue(session.online.value)
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                listener.onFailure(socket, ConnectException(), null)
                return socket
            }
        }
        assertThrows(IOException::class.java) { runBlocking { session.readSocket(origin, sockets) {} } }
        assertFalse(session.online.value)
    }

    @Test fun `a request that answers means online again`() {
        for (status in listOf(200, 500)) {
            val session = testSession { request -> answer(request, status, "") }
            val sockets = object : WebSocket.Factory {
                override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                    val socket = TestSocket(request)
                    listener.onFailure(socket, ConnectException(), null)
                    return socket
                }
            }
            assertThrows(IOException::class.java) { runBlocking { session.readSocket(origin, sockets) {} } }
            assertFalse(session.online.value)
            if (status == 200) assertEquals("", runBlocking { session.get(origin) })
            else {
                val failure = assertThrows(HttpFailure::class.java) { runBlocking { session.get(origin) } }
                assertEquals(500, failure.status)
            }
            assertTrue(session.online.value)
        }
    }

    @Test fun `a stream that opens means online again`() {
        var connections = 0
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                if (connections++ == 0) listener.onFailure(socket, ConnectException(), null)
                else listener.onOpen(socket, answer(request, 101, ""))
                return socket
            }
        }
        assertThrows(IOException::class.java) { runBlocking { session.readSocket(origin, sockets) {} } }
        assertFalse(session.online.value)
        runBlocking {
            val opened = CompletableDeferred<Unit>()
            val job = launch {
                session.readSocket(origin, sockets, onOpen = { opened.complete(Unit) }) {}
            }
            withTimeout(3000) { opened.await() }
            assertTrue(session.online.value)
            assertFalse(job.isCompleted)
            job.cancelAndJoin()
        }
    }

    @Test fun `a stream that drops after it was open does not mean offline`() {
        var connections = 0
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                if (connections++ == 0) {
                    listener.onFailure(socket, ConnectException(), null)
                } else {
                    listener.onOpen(socket, answer(request, 101, ""))
                    listener.onFailure(socket, IOException(), null)
                }
                return socket
            }
        }
        assertThrows(IOException::class.java) { runBlocking { session.readSocket(origin, sockets) {} } }
        assertFalse(session.online.value)
        assertThrows(IOException::class.java) { runBlocking { session.readSocket(origin, sockets) {} } }
        assertTrue(session.online.value)
    }

    @Test fun `a refused stream does not mean offline`() {
        assertTrue(session.online.value)
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = TestSocket(request)
                listener.onFailure(socket, IOException(), answer(request, 503, ""))
                return socket
            }
        }
        val failure = assertThrows(HttpFailure::class.java) { runBlocking { session.readSocket(origin, sockets) {} } }
        assertEquals(503, failure.status)
        assertTrue(session.online.value)
    }

    @Test fun `a request that times out does not mean offline`() {
        val session = testSession { throw SocketTimeoutException() }
        assertTrue(session.online.value)
        assertThrows(SocketTimeoutException::class.java) { runBlocking { session.get(origin) } }
        assertTrue(session.online.value)
    }
}
