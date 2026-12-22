package com.coder.agents

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit
import okhttp3.Dispatcher
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.ByteString
import org.json.JSONObject

private val testOrigin = "https://coder.example.com/".toHttpUrl()

// One deployment the tests share. Override only what a test asserts on.
internal fun testAccount(
    origin: HttpUrl = testOrigin,
    tokenUrl: HttpUrl = origin.resolve("token")!!,
    revokeUrl: HttpUrl = origin.resolve("revoke")!!,
    id: String = "user",
    username: String = "tester",
    access: String = "first",
    refresh: String = "refresh",
) = Account(origin, "client", tokenUrl, revokeUrl, id, username, Tokens(access, refresh))

// Answers without a network. Virtual time does not wait for OkHttp's threads, so tests
// that use it need the answers on their own thread.
fun testClient(ownThread: Boolean = false, routing: (Request) -> Response): OkHttpClient =
    OkHttpClient.Builder().addInterceptor { chain -> routing(chain.request()) }
        .apply { if (ownThread) dispatcher(Dispatcher(CallerExecutor())) }.build()

private class CallerExecutor : AbstractExecutorService() {
    override fun execute(command: Runnable) = command.run()
    override fun shutdown() = Unit
    override fun shutdownNow() = emptyList<Runnable>()
    override fun isShutdown() = false
    override fun isTerminated() = false
    override fun awaitTermination(timeout: Long, unit: TimeUnit) = true
}

internal fun testSession(
    account: Account = testAccount(),
    persist: (JSONObject?) -> Unit = {},
    ownThread: Boolean = false,
    routing: (Request) -> Response,
): Session = Session(account, OAuth(testClient(ownThread, routing)), persist = persist)

fun answer(request: Request, code: Int, body: String): Response =
    Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("")
        .body(body.toResponseBody()).build()

class TestSocket(private val request: Request, private val onCancel: () -> Unit = {}) : WebSocket {
    override fun request() = request
    override fun cancel() = onCancel()
    override fun queueSize() = 0L
    override fun send(text: String) = error("read only")
    override fun send(bytes: ByteString) = error("read only")
    override fun close(code: Int, reason: String?) = true
}

// Opens a socket for each path suffix and delivers its frames on the spot.
fun socketFactory(routes: Map<String, (WebSocketListener) -> Unit>) = object : WebSocket.Factory {
    override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
        routes.forEach { (path, open) -> if (request.url.encodedPath.endsWith(path)) open(listener) }
        return TestSocket(request)
    }
}

fun openSocket(listener: WebSocketListener, vararg frames: String) {
    val request = Request.Builder().url(testOrigin).build()
    listener.onOpen(TestSocket(request), answer(request, 101, ""))
    frames.forEach { listener.onMessage(TestSocket(request), it) }
}
