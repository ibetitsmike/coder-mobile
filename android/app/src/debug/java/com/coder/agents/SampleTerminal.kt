package com.coder.agents

import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject

private const val prompt = "\u001B[32mcoder@coder-dev-demo\u001B[0m:\u001B[34m~/coder\u001B[0m$ "

private val output = listOf(
    prompt + "git status --short",
    " \u001B[31mM\u001B[0m provisionerd/runner.go",
    " \u001B[31mM\u001B[0m provisionerd/runner_test.go",
    prompt + "go test ./provisionerd \\",
    "    -run Timeout -count=200",
    "ok   github.com/coder/coder/v2/provisionerd  41.2s",
    "See https://coder.com/docs for more.",
    prompt,
).joinToString("\r\n")

// A shell that prints the design's sample output, then echoes what is typed.
internal class SampleTerminal(private val screen: String) : WebSocket.Factory {
    override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
        val socket = object : WebSocket {
            override fun request() = request
            override fun queueSize() = 0L
            override fun send(text: String) = false
            override fun send(bytes: ByteString): Boolean {
                val typed = JSONObject(bytes.utf8()).optString("data")
                listener.onMessage(this, typed.replace("\r", "\r\n$prompt").replace("\u007F", "\b \b").encodeUtf8())
                return true
            }
            override fun close(code: Int, reason: String?) = true
            override fun cancel() = Unit
        }
        listener.onOpen(socket, Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(101).message("").build())
        listener.onMessage(socket, output.encodeUtf8())
        when (screen) {
            "26-workspace-terminal-exited" -> listener.onClosing(socket, 4000, "1")
            "26-workspace-terminal-offline" -> listener.onClosing(socket, 1006, "")
        }
        return socket
    }
}
