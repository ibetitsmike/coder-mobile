package com.coder.agents.demo

import com.coder.agents.auth.Account
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.io.IOException
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.Buffer
import okio.ByteString
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal fun JSONArray.rows() = List(length()) { getJSONObject(it) }

// The client still decodes normal HTTP responses and watch frames. Neither transport
// has a network fallback, even for a route not represented in the sample deployment.
internal class DemoServer(now: () -> Instant = Instant::now, read: (String) -> String) : WebSocket.Factory {
    companion object {
        val origin = "https://demo.coder.invalid".toHttpUrl()
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val offset = Duration.between(Instant.parse("2026-01-01T12:00:00Z"), Instant.now())
    private val timestamp = Regex("""\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z""")
    private val fixture: (String) -> String = { name ->
        timestamp.replace(read(name)) { Instant.parse(it.value).plus(offset).toString() }
    }
    private val user = JSONObject(fixture("user"))
    val displayName = user.getString("name")
    private val settings = DemoSettings(fixture)
    private val workspaces = DemoWorkspaces(fixture, now)
    private val chats = DemoChats(fixture, scope, this, ::publish)
    private val sockets = mutableSetOf<Subscription>()

    fun session(): Session {
        val account = Account(origin, "", origin, origin, user.getString("id"), user.getString("username"), Tokens("", ""))
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val data = try {
                dispatch(request)
            } catch (e: JSONException) {
                throw IOException(e)
            }
            response(request, data)
        }.build()
        return Session(account, OAuth(client), this) { error("A demo session cannot be saved") }
    }

    private fun response(request: Request, data: String) = Response.Builder()
        .request(request).protocol(Protocol.HTTP_1_1).code(if (data.isEmpty()) 204 else 200).message("OK")
        .body(data.toResponseBody("application/json".toMediaType())).build()

    @Synchronized private fun dispatch(request: Request): String {
        val url = request.url
        val method = request.method
        val input = request.body
        val body = if (input == null || input.contentLength() == 0L) JSONObject() else {
            if (input.contentType()?.subtype != "json") throw HttpFailure(403)
            JSONObject(Buffer().also { input.writeTo(it) }.readUtf8())
        }
        settings.handle(method, url, body)?.let { return it }
        chats.handle(method, url, body)?.let { return it }
        val result = workspaces.handle(method, url, body) ?: throw HttpFailure(404)
        if (method != "GET") {
            for (socket in sockets.filter { it.request().url.encodedPath.endsWith("/watch-ws") }) {
                workspaces.frames(socket.request().url)?.forEach(socket::offer)
            }
        }
        return result
    }

    private fun publish(path: String, frame: String) {
        for (socket in sockets) if (socket.request().url.encodedPath == path) socket.offer(frame)
    }

    @Synchronized override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
        val socket = Subscription(request)
        val url = request.url
        val frames = chats.frames(url) ?: workspaces.frames(url).orEmpty()
        sockets.add(socket)
        frames.forEach(socket::offer)
        // Only build log sockets end; agent log sockets stay open while followed.
        if (url.pathSegments.getOrNull(2) == "workspacebuilds" && url.pathSegments.last() == "logs") {
            socket.messages.close()
        }
        scope.launch {
            listener.onOpen(socket, response(request, ""))
            for (frame in socket.messages) listener.onMessage(socket, frame)
            listener.onClosing(socket, 1000, "")
        }
        return socket
    }

    private inner class Subscription(private val request: Request) : WebSocket {
        val messages = Channel<String>(Channel.UNLIMITED)
        fun offer(value: String) { messages.trySend(value) }
        override fun request() = request
        override fun queueSize() = 0L
        override fun send(bytes: ByteString) = false
        override fun send(text: String): Boolean = synchronized(this@DemoServer) {
            if (this !in sockets || !request.url.encodedPath.endsWith("/stream/git")) return false
            chats.frames(request.url)?.forEach(::offer)
            true
        }
        override fun cancel() {
            synchronized(this@DemoServer) { sockets.remove(this) }
            messages.cancel()
        }
        override fun close(code: Int, reason: String?): Boolean {
            cancel()
            return true
        }
    }

    @Synchronized fun close() {
        sockets.toList().forEach { it.cancel() }
        scope.cancel()
    }
}
