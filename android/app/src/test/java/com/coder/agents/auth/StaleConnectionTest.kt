package com.coder.agents.auth

import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class StaleConnectionTest {
    private val server = ServerSocket(0, 5, InetAddress.getByName("127.0.0.1"))
    private val sockets = CopyOnWriteArrayList<Socket>()
    private val requests = CopyOnWriteArrayList<String>()
    private val together = CyclicBarrier(2)

    init {
        thread(isDaemon = true) {
            while (true) {
                val socket = try { server.accept() } catch (_: IOException) { return@thread }
                sockets += socket
                thread(isDaemon = true) { val _ = runCatching { socket.use(::serve) } }
            }
        }
    }

    @After fun close() = server.close()

    private fun serve(socket: Socket) {
        val input = socket.getInputStream().bufferedReader()
        while (true) {
            val request = input.readLine() ?: return
            while (input.readLine().orEmpty().isNotEmpty()) continue
            requests += request.substringBeforeLast(' ')
            if ("/drop" in request) return
            if ("/slow" in request) Thread.sleep(600)
            if ("/pair" in request) together.await(5, TimeUnit.SECONDS)
            socket.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".toByteArray())
        }
    }

    private fun request(path: String) = Request.Builder().url("http://127.0.0.1:${server.localPort}$path")

    @Test fun `a read works after the server closed every kept connection`() = runBlocking {
        List(2) { async { coderHttp.send(request("/pair").build()) } }.awaitAll()
        assertEquals(2, sockets.size)
        sockets.forEach(Socket::close)
        assertEquals("ok", coderHttp.send(request("/read").build()))
        assertEquals(3, sockets.size)
    }

    @Test fun `a write the server dropped is not sent again`() {
        runBlocking { coderHttp.send(request("/read").build()) }
        assertThrows(IOException::class.java) {
            runBlocking { coderHttp.send(request("/drop").post("".toRequestBody()).build()) }
        }
        assertEquals(listOf("GET /read", "POST /drop"), requests)
        assertEquals(1, sockets.size)
    }

    @Test fun `only a slow answer may take a minute`() {
        val post = request("/create").post("".toRequestBody()).build()
        assertSame(coderHttp, coderHttp.clientFor(post))
        val slow = coderHttp.clientFor(
            request("/create").forSlowAnswer().post("".toRequestBody()).build(),
        )
        assertEquals(60_000, slow.readTimeoutMillis)
        assertEquals(60_000, slow.callTimeoutMillis)
        val get = coderHttp.clientFor(request("/read").build())
        assertTrue(get.retryOnConnectionFailure)
        assertEquals(coderHttp.callTimeoutMillis, get.callTimeoutMillis)
    }

    @Test fun `only files may take longer than the limit for a request`() = runBlocking {
        val http = coderHttp.newBuilder().callTimeout(200, TimeUnit.MILLISECONDS).build()
        assertThrows(IOException::class.java) { runBlocking { http.send(request("/slow").post("".toRequestBody()).build()) } }
        assertEquals("ok", http.send(request("/slow").forUpload().post("".toRequestBody()).build()))
        assertEquals("ok", http.forFiles().download(request("/slow").build(), 2).decodeToString())
    }
}
