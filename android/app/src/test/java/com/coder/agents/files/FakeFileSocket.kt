package com.coder.agents.files

import java.io.IOException
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject

internal class FakeFileSocket : WebSocket.Factory {
    val requests = mutableListOf<Request>()
    val sent = mutableListOf<JSONObject>()
    var listener: WebSocketListener? = null
    var socket: WebSocket? = null
    var cancellations = 0
    var acceptInput = true
    var onSend: ((JSONObject) -> Unit)? = null
    var onCreate: ((FakeFileSocket) -> Unit)? = null

    override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
        requests += request
        this.listener = listener
        val created = object : WebSocket {
            override fun request() = request
            override fun queueSize() = 0L
            override fun send(text: String) = error("Input goes out as binary frames")
            override fun send(bytes: ByteString): Boolean {
                if (!acceptInput) return false
                val input = JSONObject(bytes.utf8())
                sent += input
                onSend?.invoke(input)
                return true
            }
            override fun close(code: Int, reason: String?) = true
            override fun cancel() {
                cancellations++
            }
        }
        socket = created
        onCreate?.invoke(this)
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
