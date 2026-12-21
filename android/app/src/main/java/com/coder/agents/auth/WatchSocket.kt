package com.coder.agents.auth

import java.io.IOException
import kotlin.math.roundToLong
import kotlin.random.Random
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.channels.trySendBlocking
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.callbackFlow
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

internal suspend fun Session.watch(
    requestUrl: () -> HttpUrl,
    sockets: WebSocket.Factory = coderHttp,
    onOpen: suspend (WebSocket) -> Unit,
    onDisconnect: (Long) -> Unit = {},
    maxBackoff: Long = 10_000L,
    onText: suspend (String) -> Unit,
): Nothing {
    var backoff = 1000L
    while (true) {
        val url = requestUrl()
        try {
            readSocket(url, sockets, onOpen = { socket ->
                backoff = 1000L
                onOpen(socket)
            }, onText = onText)
        } catch (e: SessionExpired) {
            throw e
        } catch (_: IOException) {
            // A failed handshake and a disconnect follow the same retry schedule.
        }
        val retryIn = (backoff * Random.nextDouble(0.7, 1.3)).roundToLong().coerceAtMost(maxBackoff)
        onDisconnect(retryIn)
        delay(retryIn)
        backoff = (backoff * 2).coerceAtMost(maxBackoff)
    }
}

internal suspend fun Session.readSocket(
    url: HttpUrl,
    sockets: WebSocket.Factory,
    onOpen: suspend (WebSocket) -> Unit = {},
    onText: suspend (String) -> Unit,
) = authorized(url) { access ->
    val request = Request.Builder().url(url).header("Authorization", "Bearer $access").build()
    (demo ?: sockets).frames(request).collect { frame ->
        when (frame) {
            is Frame.Open -> onOpen(frame.socket)
            is Frame.Text -> onText(frame.value)
        }
    }
}

private sealed interface Frame {
    class Open(val socket: WebSocket) : Frame
    class Text(val value: String) : Frame
}

private fun WebSocket.Factory.frames(request: Request) = callbackFlow<Frame> {
    val socket = newWebSocket(request, object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            trySend(Frame.Open(webSocket))
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            // Backpressure the OkHttp reader. A full channel must not truncate a finite log stream.
            trySendBlocking(Frame.Text(text))
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            close()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            close(response?.let { HttpFailure(it.code) } ?: IOException())
        }
    })
    awaitClose { socket.cancel() }
}
