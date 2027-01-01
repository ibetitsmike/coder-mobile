package com.coder.agents.auth

import com.coder.agents.wire.parseableJson
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class BrokenResponseTest {
    private val deep = "{\"a\":" + "[".repeat(10_000) + "]".repeat(10_000) + "}"
    private val request = Request.Builder().url("https://coder.example.com/api/v2/chats").header("Authorization", "x").build()

    private fun client(status: Int, body: String) = OkHttpClient.Builder().addInterceptor {
        Response.Builder().request(it.request()).protocol(Protocol.HTTP_1_1).code(status).message("").body(body.toResponseBody()).build()
    }.build()

    @Test fun `only JSON that is nested too deeply loses its text`() {
        assertEquals("", deep.parseableJson())
        assertEquals("", (" \n" + "[".repeat(201)).parseableJson())
        for (text in listOf("", "[".repeat(200) + "]".repeat(200), "[" + "[1],".repeat(5_000) + "1]",
            """{"a":"${"[".repeat(5_000)}","b":"\"${"{".repeat(5_000)}"}""", "log " + "[".repeat(5_000))) {
            assertEquals(text, text.parseableJson())
        }
    }

    @Test fun `a response or an error that is nested too deeply is a broken one`() = runBlocking {
        assertEquals("", client(200, deep).send(request))
        assertEquals("""{"a":1}""", client(200, """{"a":1}""").send(request))
        val error = assertThrows(HttpFailure::class.java) { runBlocking { client(500, "{\"message\":" + "[".repeat(10_000)).send(request) } }
        assertEquals(500, error.status)
        assertNull(error.apiMessage)
    }

    @Test fun `so is a saved copy`() = assertEquals("", SavedCopy(deep.toByteArray(), 1).json)

    @Test fun `so is a frame of a stream`() = runBlocking {
        val sockets = object : WebSocket.Factory {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val socket = object : WebSocket {
                    override fun request() = request
                    override fun queueSize() = 0L
                    override fun send(text: String) = true
                    override fun send(bytes: ByteString) = true
                    override fun close(code: Int, reason: String?) = true
                    override fun cancel() = Unit
                }
                listener.onMessage(socket, deep)
                listener.onClosing(socket, 1000, "")
                return socket
            }
        }
        assertEquals("", (sockets.frames(request).toList().first() as SocketFrame.Text).value)
    }
}
