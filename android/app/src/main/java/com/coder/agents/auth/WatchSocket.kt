package com.coder.agents.auth

import com.coder.agents.wire.parseableJson
import java.io.IOException
import kotlin.math.roundToLong
import kotlin.random.Random
import kotlinx.coroutines.channels.ProducerScope
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString

// Session.watch has Nothing callers. A terminal watch unwinds through this
// control-flow exception instead of changing their signatures.
internal class WatchStopped : RuntimeException()

internal suspend fun Session.watch(
    requestUrl: () -> HttpUrl,
    sockets: WebSocket.Factory = coderHttp,
    onOpen: suspend (WebSocket) -> Unit,
    onDisconnect: (Long) -> Unit = {},
    maxBackoff: Long = 10_000L,
    onRejected: suspend (HttpFailure) -> Boolean = { false },
    onClose: (Int) -> Unit = {},
    onText: suspend (String) -> Unit,
): Nothing {
    var backoff = 1000L
    while (true) {
        val url = requestUrl()
        var opened = false
        try {
            readSocket(url, sockets, onOpen = { socket ->
                opened = true
                onOpen(socket)
                backoff = 1000L
            }, onClose = onClose, onText = onText)
        } catch (error: IOException) {
            if (!opened && error is HttpFailure && onRejected(error)) continue
            // A failed handshake and a disconnect follow the same retry schedule.
        }
        val retryIn = (backoff * Random.nextDouble(0.7, 1.3)).roundToLong().coerceAtMost(maxBackoff)
        onDisconnect(retryIn)
        delay(retryIn)
        backoff = (backoff * 2).coerceAtMost(maxBackoff)
    }
}

/**
 * Tells [show] about a stream that stays down. A server restart ends a stream
 * for less time than this (OUTAGE_NOTICE_MS in streamNotice.ts).
 */
internal suspend fun Flow<Boolean>.showOutage(show: (Boolean) -> Unit) = collectLatest { down ->
    if (down) delay(30_000)
    show(down)
}

internal suspend fun Session.readSocket(
    url: HttpUrl,
    sockets: WebSocket.Factory,
    onOpen: suspend (WebSocket) -> Unit = {},
    onClose: (Int) -> Unit = {},
    onText: suspend (String) -> Unit,
) = readFrames(url, sockets) { frame ->
    when (frame) {
        is SocketFrame.Open -> onOpen(frame.socket)
        is SocketFrame.Text -> onText(frame.value)
        is SocketFrame.Bytes -> {}
        is SocketFrame.Closing -> onClose(frame.code)
    }
}

internal suspend fun Session.readFrames(
    url: HttpUrl,
    sockets: WebSocket.Factory,
    onFrame: suspend (SocketFrame) -> Unit,
) {
    var opened = false
    try {
        authorized(url) { access ->
            val request = Request.Builder().url(url).header("Authorization", "Bearer $access").build()
            (demo ?: sockets).frames(request).collect { frame ->
                if (frame is SocketFrame.Open) { opened = true; answered(true) }
                onFrame(frame)
            }
        }
    } catch (error: IOException) {
        if (!opened && error !is HttpFailure) answered(false)
        // A stream that drops after it was open changes nothing; its next attempt decides.
        throw error
    }
}

internal sealed interface SocketFrame {
    class Open(val socket: WebSocket) : SocketFrame
    class Text(val value: String) : SocketFrame
    class Bytes(val value: ByteString) : SocketFrame
    class Closing(val code: Int, val reason: String) : SocketFrame
}

// Keep a slow collector from letting a large stream queue without bound.
private const val waitingFrames = 4

// Holds the OkHttp reader back while the queue is full. trySendBlocking would hold it for ever
// when the collector is cancelled meanwhile.
private fun ProducerScope<SocketFrame>.pass(frame: SocketFrame) {
    if (trySend(frame).isSuccess) return
    val _ = runCatching { runBlocking(coroutineContext.job) { runCatching { send(frame) } } }
}

internal fun WebSocket.Factory.frames(request: Request) = callbackFlow<SocketFrame> {
    val budget = MessageBudget()
    val socket = newWebSocket(request.newBuilder().tag(MessageBudget::class.java, budget).build(), object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            trySend(SocketFrame.Open(webSocket))
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            budget.reset()
            // Backpressure the OkHttp reader. A full channel must not truncate a finite log stream.
            pass(SocketFrame.Text(text.parseableJson()))
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            budget.reset()
            pass(SocketFrame.Bytes(bytes))
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            pass(SocketFrame.Closing(code, reason))
            close()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            close(response?.let { HttpFailure(it.code) } ?: IOException())
        }
    })
    awaitClose { socket.cancel() }
}.buffer(waitingFrames)
