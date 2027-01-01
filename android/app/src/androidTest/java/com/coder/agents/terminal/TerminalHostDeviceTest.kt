package com.coder.agents.terminal

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import org.connectbot.terminal.TerminalEmulator
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test

// The emulator is native code, so the JVM tests cannot make one.
class TerminalHostDeviceTest {
    private class Pty : WebSocket.Factory {
        @Volatile var listener: WebSocketListener? = null
        @Volatile var socket: WebSocket? = null
        override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket = object : WebSocket {
            override fun request() = request
            override fun queueSize() = 0L
            override fun send(text: String) = true
            override fun send(bytes: ByteString) = true
            override fun close(code: Int, reason: String?) = true
            override fun cancel() = Unit
        }.also {
            listener.onOpen(it, Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(101).message("").build())
            socket = it
            this.listener = listener
        }
        // A full queue holds its caller back, which must not be the main thread.
        suspend fun print(text: String) = withContext(Dispatchers.IO) { listener?.onMessage(socket!!, text.encodeUtf8()) }
    }

    private val failures = CopyOnWriteArrayList<Throwable>()
    private val scope = CoroutineScope(Dispatchers.Main + Job() + CoroutineExceptionHandler { _, error -> failures += error })
    private val pty = Pty()
    private val host = run {
        val origin = "https://coder.example.com/".toHttpUrl()
        val client = OkHttpClient.Builder().addInterceptor { throw IOException() }.build()
        val session = Session(Account(origin, "client", origin, origin, "sample", "demo", Tokens("sample", "sample")), OAuth(client)) {}
        TerminalHost("t", TerminalTarget("workspace", "agent", "token"), session, scope, pty)
    }

    @After fun end() { scope.cancel() }

    private fun TerminalEmulator.open() = runCatching { writeInput(byteArrayOf()) }.isSuccess

    @Test fun aRefreshClosesTheOldEmulatorWhenNothingShowsIt() = runBlocking(Dispatchers.Main) {
        host.attach()
        val old = host.emulator
        val hide = host.show()
        delay(1_000)
        repeat(20) { pty.print("line $it\r\n".repeat(4_000)) }
        host.refresh()
        assertNotSame(old, host.emulator)
        delay(3_000)
        assertTrue(old.open())
        hide()
        assertTrue(old.open())
        delay(1_500)
        assertFalse(old.open())
        assertTrue(host.emulator.open())
        assertEquals(emptyList<Throwable>(), failures.toList())
    }

    @Test fun anEndedTerminalClosesItsEmulatorOnceDuringOutput() = runBlocking(Dispatchers.Main) {
        host.attach()
        val emulator = host.emulator
        delay(1_000)
        repeat(20) { pty.print("line $it\r\n".repeat(4_000)) }
        host.close()
        host.close()
        pty.print("late")
        delay(4_000)
        assertFalse(emulator.open())
        assertEquals(emptyList<Throwable>(), failures.toList())
    }
}
