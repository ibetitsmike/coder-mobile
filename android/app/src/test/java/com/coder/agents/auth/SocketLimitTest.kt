package com.coder.agents.auth

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.Deflater
import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class SocketLimitTest {
    private fun client() = OkHttpClient.Builder().addInterceptor(limitSockets).build()

    private fun collectFrames(client: OkHttpClient, url: HttpUrl, count: Int): List<SocketFrame> = runBlocking {
        withTimeout(15_000) {
            client.frames(Request.Builder().url(url).build()).take(count).toList()
        }
    }

    private fun collectError(client: OkHttpClient, url: HttpUrl, frames: MutableList<SocketFrame>) {
        assertThrows(IOException::class.java) {
            runBlocking {
                withTimeout(15_000) {
                    client.frames(Request.Builder().url(url).build()).collect { frames += it }
                }
            }
        }
    }

    @Test fun `upgrade request does not offer compression`() {
        val server = RawServer { socket, output ->
            output.frame(1, "ok".toByteArray())
            socket.waitForClient()
        }
        try {
            val frames = collectFrames(client(), server.url, 2)
            assertTrue(frames[0] is SocketFrame.Open)
            assertEquals("ok", (frames[1] as SocketFrame.Text).value)
            assertNull(server.requestHeaders.get()["sec-websocket-extensions"])
        } finally {
            server.close()
        }
    }

    @Test fun `an announced message ends at the byte budget`() {
        val server = RawServer { _, output ->
            output.frameHeader(1, 1_073_741_824L)
            val chunk = ByteArray(64 * 1024)
            try {
                while (output.bytes < maxSocketMessage + 64L * 1024 * 1024) {
                    output.write(chunk)
                    output.flush()
                }
                output.closeFrame()
            } catch (_: IOException) {
            }
        }
        try {
            collectError(client(), server.url, mutableListOf())
            assertTrue(server.bytes >= maxSocketMessage)
            assertTrue("server wrote ${server.bytes} bytes", server.bytes < maxSocketMessage + 32L * 1024 * 1024)
        } finally {
            server.close()
        }
    }

    @Test fun `a fragmented message over the byte budget ends the flow`() {
        val server = RawServer { socket, output ->
            output.frame(1, ByteArray(64 * 1024), final = false)
            output.frame(0, ByteArray(maxSocketMessage.toInt()))
            output.closeFrame()
            socket.waitForClient()
        }
        try {
            val frames = mutableListOf<SocketFrame>()
            collectError(client(), server.url, frames)
            assertTrue(frames.none { it is SocketFrame.Text || it is SocketFrame.Bytes })
        } finally {
            server.close()
        }
    }

    @Test fun `small messages are budgeted separately`() {
        val count = 9
        val payload = ByteArray(1024 * 1024) { 'a'.code.toByte() }
        val server = RawServer { socket, output ->
            repeat(count) { output.frame(1, payload) }
            socket.waitForClient()
        }
        try {
            val frames = collectFrames(client(), server.url, count + 1)
            val messages = frames.filterIsInstance<SocketFrame.Text>()
            assertEquals(count, messages.size)
            assertTrue(messages.all { it.value.length == payload.size })
        } finally {
            server.close()
        }
    }

    @Test fun `a slow reader holds the stream back`() = runBlocking {
        val payload = ByteArray(1024 * 1024) { 'x'.code.toByte() }
        val server = RawServer { socket, output ->
            try {
                repeat(100) { output.frame(1, payload) }
            } catch (_: IOException) {
            }
            socket.waitForClient()
        }
        val firstText = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val collection = launch {
            client().frames(Request.Builder().url(server.url).build()).take(2).collect { frame ->
                if (frame is SocketFrame.Text) {
                    firstText.complete(Unit)
                    release.await()
                }
            }
        }
        try {
            withTimeout(10_000) { firstText.await() }
            withTimeout(10_000) {
                var previous = server.bytes
                var stableFor = 0
                while (stableFor < 500) {
                    delay(100)
                    val current = server.bytes
                    if (current == previous) stableFor += 100
                    else {
                        previous = current
                        stableFor = 0
                    }
                }
            }
            assertTrue("server wrote ${server.bytes} bytes", server.bytes < 32L * 1024 * 1024)
        } finally {
            release.complete(Unit)
            collection.cancelAndJoin()
            server.close()
        }
    }

    @Test fun `a slow reader still gets every message`() = runBlocking {
        val server = RawServer { socket, output ->
            repeat(40) { output.frame(1, it.toString().toByteArray()) }
            output.closeFrame()
            socket.waitForClient()
        }
        try {
            val frames = mutableListOf<SocketFrame>()
            withTimeout(15_000) {
                client().frames(Request.Builder().url(server.url).build()).collect { frame ->
                    frames += frame
                    if (frame is SocketFrame.Text) delay(5)
                }
            }
            assertEquals(List(40) { it.toString() }, frames.filterIsInstance<SocketFrame.Text>().map { it.value })
            assertTrue(frames.last() is SocketFrame.Closing)
        } finally {
            server.close()
        }
    }

    @Test fun `a message at the byte limit arrives as text and binary`() {
        for (binary in listOf(false, true)) {
            val payload = ByteArray(maxSocketMessage.toInt()) {
                if (binary) 1 else 'a'.code.toByte()
            }
            repeat(20) {
                val server = RawServer { socket, output ->
                    output.frame(if (binary) 2 else 1, payload)
                    socket.waitForClient()
                }
                try {
                    val frames = collectFrames(client(), server.url, 2)
                    if (binary) assertEquals(payload.size, (frames[1] as SocketFrame.Bytes).value.size)
                    else assertEquals(payload.size, (frames[1] as SocketFrame.Text).value.length)
                } finally {
                    server.close()
                }
            }
        }
    }

    @Test fun `a compressed message is rejected when compression was not offered`() {
        val server = RawServer(extensions = "permessage-deflate") { socket, output ->
            val deflater = Deflater(Deflater.DEFAULT_COMPRESSION, true)
            deflater.setInput("compressed message".toByteArray())
            deflater.finish()
            val buffer = ByteArray(1024)
            val size = deflater.deflate(buffer)
            deflater.end()
            output.frame(1, buffer.copyOf(size), compressed = true)
            output.closeFrame()
            socket.waitForClient()
        }
        try {
            val frames = mutableListOf<SocketFrame>()
            collectError(client(), server.url, frames)
            assertTrue(frames.none { it is SocketFrame.Text || it is SocketFrame.Bytes })
            assertNull(server.requestHeaders.get()["sec-websocket-extensions"])
        } finally {
            server.close()
        }
    }
}

private class RawServer(
    extensions: String? = null,
    handler: (Socket, CountingOutputStream) -> Unit,
) {
    private val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
    private val written = AtomicLong()
    private val worker: Thread

    @Volatile
    private var client: Socket? = null

    val url: HttpUrl = "http://127.0.0.1:${server.localPort}/stream".toHttpUrl()
    val requestHeaders = AtomicReference<Map<String, String>>()
    val bytes: Long get() = written.get()

    init {
        worker = thread(isDaemon = true, name = "raw-websocket-server") {
            try {
                server.accept().use { socket ->
                    client = socket
                    val input = socket.getInputStream()
                    val headers = readHeaders(input)
                    requestHeaders.set(headers)
                    val key = requireNotNull(headers["sec-websocket-key"])
                    val accept = Base64.getEncoder().encodeToString(
                        MessageDigest.getInstance("SHA-1").digest(
                            (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").toByteArray(StandardCharsets.US_ASCII),
                        ),
                    )
                    val response = buildString {
                        append("HTTP/1.1 101 Switching Protocols\r\n")
                        append("Upgrade: websocket\r\n")
                        append("Connection: Upgrade\r\n")
                        append("Sec-WebSocket-Accept: $accept\r\n")
                        if (extensions != null) append("Sec-WebSocket-Extensions: $extensions\r\n")
                        append("\r\n")
                    }
                    val output = socket.getOutputStream()
                    output.write(response.toByteArray(StandardCharsets.US_ASCII))
                    output.flush()
                    handler(socket, CountingOutputStream(output, written))
                }
            } catch (_: Exception) {
            }
        }
    }

    fun close() {
        server.close()
        client?.close()
        worker.join(5000)
    }
}

private class CountingOutputStream(
    private val output: OutputStream,
    private val counter: AtomicLong,
) : OutputStream() {
    val bytes: Long get() = counter.get()

    override fun write(value: Int) {
        output.write(value)
        counter.incrementAndGet()
    }

    override fun write(buffer: ByteArray, offset: Int, length: Int) {
        output.write(buffer, offset, length)
        counter.addAndGet(length.toLong())
    }

    override fun flush() = output.flush()
}

private fun readHeaders(input: InputStream): Map<String, String> {
    val headers = mutableMapOf<String, String>()
    while (true) {
        val line = readLine(input) ?: break
        if (line.isEmpty()) break
        val colon = line.indexOf(':')
        if (colon > 0) headers[line.substring(0, colon).lowercase()] = line.substring(colon + 1).trim()
    }
    return headers
}

private fun readLine(input: InputStream): String? {
    val bytes = java.io.ByteArrayOutputStream()
    while (true) {
        val next = input.read()
        if (next < 0) return if (bytes.size() == 0) null else bytes.toString(StandardCharsets.US_ASCII)
        if (next == '\r'.code) {
            if (input.read() == '\n'.code) return bytes.toString(StandardCharsets.US_ASCII)
        }
        bytes.write(next)
    }
}

private fun OutputStream.frameHeader(
    opcode: Int,
    length: Long,
    final: Boolean = true,
    compressed: Boolean = false,
) {
    var first = opcode
    if (final) first = first or 0x80
    if (compressed) first = first or 0x40
    write(first)
    when {
        length < 126 -> write(length.toInt())
        length <= 65_535 -> {
            write(126)
            write((length ushr 8).toInt() and 0xff)
            write(length.toInt() and 0xff)
        }
        else -> {
            write(127)
            for (shift in 56 downTo 0 step 8) write((length ushr shift).toInt() and 0xff)
        }
    }
}

private fun OutputStream.frame(
    opcode: Int,
    payload: ByteArray,
    final: Boolean = true,
    compressed: Boolean = false,
) {
    frameHeader(opcode, payload.size.toLong(), final, compressed)
    write(payload)
    flush()
}

private fun OutputStream.closeFrame() = frame(8, byteArrayOf(0x03, 0xe8.toByte()))

private fun Socket.waitForClient() {
    soTimeout = 5000
    try {
        getInputStream().read()
    } catch (_: IOException) {
    }
}
