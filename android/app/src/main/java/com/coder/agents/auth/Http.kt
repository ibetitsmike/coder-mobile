package com.coder.agents.auth

import com.coder.agents.wire.parseableJson
import java.io.IOException
import java.io.InterruptedIOException
import java.io.OutputStream
import java.net.SocketException
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Dispatcher
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody
import org.json.JSONException
import org.json.JSONObject

internal val coderHttp = OkHttpClient.Builder()
    .addInterceptor(limitSockets)
    .followRedirects(false)
    // A write must not reach the deployment twice. Reads turn this on in receive.
    .retryOnConnectionFailure(false)
    .callTimeout(15, TimeUnit.SECONDS)
    // Without pings a socket on a lost network would look connected for minutes.
    .pingInterval(20, TimeUnit.SECONDS)
    // Opening a chat sends more than the default five requests at once.
    .dispatcher(Dispatcher().apply { maxRequestsPerHost = 20 })
    .build()

/** Tags a request that sends a file. */
internal object FileUpload

internal fun Request.Builder.forUpload() = tag(FileUpload::class.java, FileUpload)

/** Tags a request whose answer can take long, such as one that creates a workspace. */
internal object SlowAnswer

internal fun Request.Builder.forSlowAnswer() = tag(SlowAnswer::class.java, SlowAnswer)

// A big file takes minutes. It may take as long as it needs while bytes move, so only a stalled one fails.
internal fun OkHttpClient.forFiles(): OkHttpClient = newBuilder().callTimeout(0, TimeUnit.SECONDS)
    .writeTimeout(1, TimeUnit.MINUTES).readTimeout(1, TimeUnit.MINUTES).build()

// A proxy can hold a whole upload back before it passes it on, so the answer can take longer than the last byte.
private fun OkHttpClient.forUpload() = forFiles().newBuilder().readTimeout(5, TimeUnit.MINUTES).build()

internal class HttpFailure(
    val status: Int,
    val apiMessage: String? = null,
    val detail: String? = null,
    val validations: Int = 0,
    // {field: detail} of the response's validations, for form field errors.
    val fields: Map<String, String> = emptyMap(),
) : IOException()

// SocketTimeoutException and OkHttp's call timeout extend InterruptedIOException;
// ConnectException and NoRouteToHostException extend SocketException.
internal val Exception.deploymentUnreachable: Boolean
    get() = this is UnknownHostException || this is SocketException || this is InterruptedIOException

private fun Response.failure(): HttpFailure {
    val path = request.url.encodedPath
    val api = path.startsWith("/api/v2/") || path.startsWith("/api/experimental/")
    if (code == 401 || request.header("Authorization") == null || !api) {
        return HttpFailure(code)
    }
    val data = try {
        JSONObject(peekBody(16 * 1024).string().parseableJson())
    } catch (_: JSONException) {
        return HttpFailure(code)
    } catch (_: IOException) {
        return HttpFailure(code)
    }
    fun field(name: String) = (data.opt(name) as? String)?.trim()?.takeIf { it.isNotEmpty() }
    val rows = data.optJSONArray("validations")
    val fields = buildMap {
        for (index in 0 until (rows?.length() ?: 0)) {
            val validation = rows!!.optJSONObject(index) ?: continue
            val name = validation.optString("field")
            if (name.isNotEmpty()) put(name, validation.optString("detail"))
        }
    }
    return HttpFailure(code, field("message"), field("detail"), rows?.length() ?: 0, fields)
}

internal class ResponseTooLarge : IOException()

internal suspend fun OkHttpClient.send(request: Request, maxBytes: Long = 1024L * 1024): String =
    receive(request.newBuilder().header("Accept", "application/json").build(), maxBytes) { it?.string().orEmpty().parseableJson() }

internal suspend fun OkHttpClient.download(request: Request, maxBytes: Int): ByteArray =
    receive(request, maxBytes.toLong()) { it?.bytes() ?: ByteArray(0) }

internal suspend fun OkHttpClient.downloadTo(request: Request, maxBytes: Long, target: OutputStream) =
    receive(request) { body ->
        if (body == null) throw IOException()
        if (body.contentLength() > maxBytes) throw ResponseTooLarge()
        val input = body.byteStream()
        val buffer = ByteArray(32 * 1024)
        var total = 0L
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            total += count
            if (total > maxBytes) throw ResponseTooLarge()
            target.write(buffer, 0, count)
        }
        if (total == 0L || body.contentLength() >= 0 && total != body.contentLength()) throw IOException()
    }

private suspend fun <T> OkHttpClient.receive(request: Request, maxBytes: Long, read: (ResponseBody?) -> T): T =
    receive(request) { body ->
        if (body?.source()?.request(maxBytes + 1) == true) throw ResponseTooLarge()
        read(body)
    }

internal fun OkHttpClient.clientFor(request: Request): OkHttpClient {
    // OkHttp notices that the server closed a kept connection before it sends a write, but not before a read.
    return when {
        request.method == "GET" -> newBuilder().retryOnConnectionFailure(true).build()
        request.tag(FileUpload::class.java) != null -> forUpload()
        request.tag(SlowAnswer::class.java) != null -> newBuilder().callTimeout(1, TimeUnit.MINUTES)
            .readTimeout(1, TimeUnit.MINUTES).build()
        else -> this
    }
}

private suspend fun <T> OkHttpClient.receive(request: Request, read: (ResponseBody?) -> T): T =
    suspendCancellableCoroutine { continuation ->
        val call = clientFor(request).newCall(request)
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)

            override fun onResponse(call: Call, response: Response) {
                continuation.resumeWith(runCatching {
                    response.use {
                        if (!it.isSuccessful) throw it.failure()
                        read(it.body)
                    }
                })
            }
        })
    }

internal suspend fun <T> optionalRequest(allowMissing: Boolean = true, request: suspend () -> T): T? = try {
    request()
} catch (error: IOException) {
    if (!allowMissing && error is HttpFailure && (error.status == 404 || error.status == 403)) throw error
    null
} catch (_: JSONException) {
    null
}
