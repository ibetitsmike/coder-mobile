package com.coder.agents.auth

import com.coder.agents.demo.DemoServer
import com.coder.agents.conversation.RemoteImageSource
import com.coder.agents.conversation.thumbnailSource
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal const val callbackUri = "com.coder.mobile://oauth2/callback"
internal const val sessionKey = "session"

internal class OAuth(private val http: OkHttpClient = coderHttp) {
    suspend fun register(endpoints: Endpoints, saved: JSONObject?): JSONObject {
        if (saved != null) {
            val uri = endpoints.origin.requireLocalEndpoint(saved.getString("registration_client_uri"))
            val request = Request.Builder().url(uri)
                .header("Authorization", "Bearer ${saved.getString("registration_access_token")}").build()
            try {
                http.send(request)
                return saved
            } catch (failure: HttpFailure) {
                if (failure.status != 401 && failure.status != 404) throw failure
            }
        }
        val body = JSONObject()
            .put("client_name", "Coder Agents for Android")
            .put("redirect_uris", JSONArray().put(callbackUri))
            .put("grant_types", JSONArray().put("authorization_code").put("refresh_token"))
            .put("response_types", JSONArray().put("code"))
            .put("token_endpoint_auth_method", "none")
        val request = Request.Builder().url(endpoints.register)
            .post(body.toString().toRequestBody("application/json".toMediaType())).build()
        val response = JSONObject(http.send(request))
        require(response.optString("token_endpoint_auth_method") == "none" && response.isNull("client_secret"))
        val uri = endpoints.registrationClientUri(response.getString("registration_client_uri"))
        return JSONObject()
            .put("client_id", response.required("client_id"))
            .put("registration_client_uri", uri.toString())
            .put("registration_access_token", response.required("registration_access_token"))
    }

    suspend fun exchange(endpoints: Endpoints, clientId: String, code: String, verifier: String): Account {
        val body = FormBody.Builder().add("grant_type", "authorization_code").add("client_id", clientId)
            .add("code", code).add("code_verifier", verifier).add("redirect_uri", callbackUri).build()
        val tokens = tokens(endpoints.token, body)
        try {
            val user = JSONObject(request(Request.Builder().url(endpoints.origin.resolve("/api/v2/users/me")!!).build(), tokens.access))
            return Account(endpoints.origin, clientId, endpoints.token, endpoints.revoke,
                user.required("id"), user.required("username"), tokens, user.avatar(endpoints.origin))
        } catch (e: Exception) {
            withContext(NonCancellable) { runCatching { revoke(endpoints.revoke, clientId, tokens.refresh) } }
            throw e
        }
    }

    suspend fun request(request: Request, access: String): String = http.send(
        request.newBuilder().header("Authorization", "Bearer $access").build(),
        maxBytes = 8L * 1024 * 1024,
    )

    suspend fun download(url: HttpUrl, access: String, maxBytes: Int) = http.forFiles().download(
        Request.Builder().url(url).header("Authorization", "Bearer $access").build(), maxBytes,
    )

    suspend fun downloadTo(url: HttpUrl, access: String, maxBytes: Long, target: OutputStream) =
        http.forFiles().downloadTo(Request.Builder().url(url).header("Authorization", "Bearer $access").build(), maxBytes, target)

    suspend fun refresh(account: Account): Tokens = tokens(account.tokenUrl, FormBody.Builder()
        .add("grant_type", "refresh_token").add("client_id", account.clientId)
        .add("refresh_token", account.tokens.refresh).build())

    private suspend fun tokens(url: HttpUrl, body: FormBody): Tokens {
        val response = JSONObject(http.send(Request.Builder().url(url).post(body).build()))
        require(response.optString("token_type").equals("Bearer", ignoreCase = true))
        return Tokens(response.required("access_token"), response.required("refresh_token"))
    }

    suspend fun revoke(url: HttpUrl, clientId: String, refresh: String) {
        val body = FormBody.Builder().add("token", refresh).add("client_id", clientId).build()
        http.send(Request.Builder().url(url).post(body).build())
    }
}

private fun JSONObject.required(key: String): String =
    (opt(key) as? String)?.takeIf { it.isNotBlank() } ?: throw JSONException(key)

private fun JSONObject.avatar(origin: HttpUrl): RemoteImageSource? = thumbnailSource(opt("avatar_url") as? String, origin)

internal class Tokens(val access: String, val refresh: String)

internal class Account(
    val origin: HttpUrl,
    val clientId: String,
    val tokenUrl: HttpUrl,
    val revokeUrl: HttpUrl,
    val id: String,
    val username: String,
    var tokens: Tokens,
    val avatar: RemoteImageSource? = null,
) {
    val host = origin.toString().removePrefix("https://").removeSuffix("/")
    val preferenceKey = "$origin$id"

    fun encode(): JSONObject = JSONObject()
        .put("origin", origin.toString()).put("client_id", clientId)
        .put("token_endpoint", tokenUrl.toString()).put("revocation_endpoint", revokeUrl.toString())
        .put("id", id).put("username", username).put("avatar_url", avatar?.url?.toString())
        .put("access_token", tokens.access).put("refresh_token", tokens.refresh)

    companion object {
        fun decode(data: JSONObject): Account {
            val origin = data.getString("origin").toHttpUrl()
            return Account(origin, data.required("client_id"),
                origin.requireLocalEndpoint(data.getString("token_endpoint")),
                origin.requireLocalEndpoint(data.getString("revocation_endpoint")),
                data.required("id"), data.required("username"),
                Tokens(data.required("access_token"), data.required("refresh_token")), data.avatar(origin))
        }
    }
}

// Ends the coroutine that needed the session like a cancellation, without an error on its
// screen. SignInModel returns to sign-in when the account is removed.
internal class SessionExpired : CancellationException()

internal class Session(
    val account: Account,
    private val oauth: OAuth,
    val demo: DemoServer? = null,
    private val persist: suspend (JSONObject?) -> Unit,
) {
    private val mutex = Mutex()
    private var retired = false
    private val connection = MutableStateFlow(true)
    /** False from the first stream that cannot connect until the deployment answers again. */
    val online: StateFlow<Boolean> get() = connection
    internal fun answered(value: Boolean) { connection.value = value }

    suspend fun get(url: HttpUrl): String = request(Request.Builder().url(url).build())

    suspend fun request(request: Request): String = authorized(request.url) { oauth.request(request, it) }

    suspend fun download(url: HttpUrl, maxBytes: Int): ByteArray = authorized(url) { oauth.download(url, it, maxBytes) }

    suspend fun downloadTo(url: HttpUrl, maxBytes: Long, target: OutputStream) =
        authorized(url) { oauth.downloadTo(url, it, maxBytes, target) }

    internal suspend fun <T> authorized(url: HttpUrl, send: suspend (String) -> T): T {
        require(url.isHttps && url.host == account.origin.host && url.port == account.origin.port)
        val original = mutex.withLock {
            if (retired) throw SessionExpired()
            account.tokens
        }
        try {
            return answer(original.access, send)
        } catch (e: HttpFailure) {
            if (e.status != 401) throw e
        }
        // Coder rotates the refresh token on use. A second 401 must reuse the first refresh.
        val current = mutex.withLock {
            if (retired) throw SessionExpired()
            if (account.tokens === original) {
                withContext(NonCancellable) {
                    try {
                        account.tokens = oauth.refresh(account)
                        persist(account.encode())
                    } catch (e: HttpFailure) {
                        if (e.status != 400 && e.status != 401) throw e
                        retire()
                        throw SessionExpired()
                    }
                }
            }
            account.tokens
        }
        try {
            return answer(current.access, send)
        } catch (failure: HttpFailure) {
            if (failure.status != 401) throw failure
            mutex.withLock {
                if (!retired && account.tokens !== current) throw failure
                if (!retired) withContext(NonCancellable) { retire() }
            }
            throw SessionExpired()
        }
    }

    private suspend fun <T> answer(access: String, send: suspend (String) -> T): T = try {
        send(access).also { answered(true) }
    } catch (failure: HttpFailure) {
        answered(true)
        throw failure
    }

    // Wait for any token rotation to finish before another deployment owns the active slot.
    suspend fun deactivate() = mutex.withLock { retired = true }

    suspend fun signOut() = mutex.withLock {
        if (!retired) withContext(NonCancellable) {
            try {
                retire()
            } finally {
                oauth.revoke(account.revokeUrl, account.clientId, account.tokens.refresh)
            }
        }
    }

    private suspend fun retire() {
        retired = true
        persist(null)
    }
}
