package com.coder.agents.auth

import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SocketFramesTest {
    private val listener = CompletableDeferred<WebSocketListener>()
    private lateinit var socket: WebSocket
    private val sockets = WebSocket.Factory { request, listener ->
        socket = object : WebSocket {
            override fun request() = request
            override fun queueSize() = 0L
            override fun send(text: String) = true
            override fun send(bytes: ByteString) = true
            override fun close(code: Int, reason: String?) = true
            override fun cancel() = Unit
        }
        this.listener.complete(listener)
        socket
    }

    @Test fun `a cancelled collector lets a waiting reader go`() = runBlocking {
        val collecting = launch(Dispatchers.Default) {
            sockets.frames(Request.Builder().url("https://coder.example.com").build()).collect { awaitCancellation() }
        }
        val listener = listener.await()
        val reader = thread { repeat(10) { listener.onMessage(socket, ByteString.EMPTY) } }
        reader.join(300)
        assertTrue(reader.isAlive)
        collecting.cancelAndJoin()
        reader.join(5_000)
        assertFalse(reader.isAlive)
    }
}
