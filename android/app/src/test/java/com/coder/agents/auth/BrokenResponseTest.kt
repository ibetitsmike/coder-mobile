package com.coder.agents.auth

import com.coder.agents.wire.deepPart
import com.coder.agents.wire.parseableJson
import com.coder.agents.workspaces.decodeDefaultSchedule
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
import org.json.JSONException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class BrokenResponseTest {
    private fun lists(levels: Int, inside: String = "") = "[".repeat(levels) + inside + "]".repeat(levels)
    private val deep = "{\"a\":${lists(10_000)},\"b\":1}"
    private val read = "{\"a\":${lists(63, "\"$deepPart\"")},\"b\":1}"
    private val request = Request.Builder().url("https://coder.example.com/api/v2/chats").header("Authorization", "x").build()

    private fun client(status: Int, body: String) = OkHttpClient.Builder().addInterceptor {
        Response.Builder().request(it.request()).protocol(Protocol.HTTP_1_1).code(status).message("").body(body.toResponseBody()).build()
    }.build()

    @Test fun `only what is nested too deeply is replaced`() {
        assertEquals(read, deep.parseableJson())
        val row = "{\"x\":\"]}\\\"[\"}"
        assertEquals(lists(64, "\"$deepPart\",1,\"$deepPart\""), lists(64, "$row,1,[[$row],2]").parseableJson())
        for (text in listOf("", lists(64), "[" + "[1],".repeat(5_000) + "1]",
            """{"a":"${"[".repeat(5_000)}","b":"\"${"{".repeat(5_000)}"}""", "log " + "[".repeat(5_000))) {
            assertEquals(text, text.parseableJson())
        }
    }

    @Test fun `the rest of a response or an error is read`() = runBlocking {
        assertEquals(read, client(200, deep).send(request))
        val error = assertThrows(HttpFailure::class.java) {
            runBlocking { client(500, "{\"message\":\"Full\",\"validations\":${lists(1_000)}}").send(request) }
        }
        assertEquals("Full", error.apiMessage)
    }

    @Test fun `so is the rest of a saved copy`() = assertEquals(read, SavedCopy(deep.toByteArray(), 1).json)

    @Test fun `a default schedule that is not complete is not read, since a save sends all of it back`() {
        assertThrows(JSONException::class.java) { decodeDefaultSchedule(deep.parseableJson(), "UTC") }
    }

    @Test fun `so is the rest of a frame of a stream`() = runBlocking {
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
        assertEquals(read, (sockets.frames(request).toList().first() as SocketFrame.Text).value)
    }
}
