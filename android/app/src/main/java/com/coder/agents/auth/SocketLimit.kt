package com.coder.agents.auth

import okhttp3.Interceptor
import okio.Buffer
import okio.ForwardingSource
import okio.Socket
import okio.Source

internal const val maxSocketMessage = 8L * 1024 * 1024

internal class MessageBudget(
    // Socket reads include frame headers, so allow their overhead beyond the message size.
    private val limit: Long = maxSocketMessage + 64 * 1024,
) {
    private var read = 0L

    // OkHttp delivers messages on its reader thread, so this needs no lock.
    fun take(bytes: Long) {
        read += bytes
        if (read > limit) throw ResponseTooLarge()
    }

    fun reset() {
        read = 0L
    }
}

internal val limitSockets = Interceptor { chain ->
    val original = chain.request()
    if (original.header("Upgrade")?.equals("websocket", ignoreCase = true) != true) {
        return@Interceptor chain.proceed(original)
    }
    val request = original.newBuilder().removeHeader("Sec-WebSocket-Extensions").build()
    var response = chain.proceed(request)
    if (response.header("Sec-WebSocket-Extensions") != null) {
        response = response.newBuilder().removeHeader("Sec-WebSocket-Extensions").build()
    }
    val budget = request.tag(MessageBudget::class.java)
    val socket = response.socket
    if (socket != null && budget != null) {
        val limited = object : Socket by socket {
            override val source: Source = object : ForwardingSource(socket.source) {
                override fun read(sink: Buffer, byteCount: Long): Long {
                    val count = super.read(sink, byteCount)
                    if (count > 0) budget.take(count)
                    return count
                }
            }
        }
        response = response.newBuilder().socket(limited).build()
    }
    response
}
