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

internal val HttpUrl.displayHost get() = toString().removePrefix("https://").removeSuffix("/")

private const val pastedClient = "session-token"

/** The page that creates and shows a session token, the one `coder login` opens. */
internal fun tokenPage(origin: HttpUrl): HttpUrl = origin.resolve("/cli-auth")!!

/** The pasted token without surrounding space. Null for text that cannot be one and does not fit in a header. */
internal fun sessionToken(text: String): String? = text.trim().takeIf { it.isNotEmpty() && it.all { char -> char in '!'..'~' } }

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
            return account(endpoints.origin, clientId, endpoints.token, endpoints.revoke, tokens)
        } catch (e: Exception) {
            withContext(NonCancellable) { runCatching { revoke(endpoints.revoke, clientId, tokens) } }
            throw e
        }
    }

    /** The account of a pasted session token (DECISIONS O18). It has no OAuth client, so only signing out has an address. */
    suspend fun paste(origin: HttpUrl, token: String): Account =
        account(origin, pastedClient, origin, origin.resolve("/api/v2/users/logout")!!, Tokens(token, null))

    private suspend fun account(origin: HttpUrl, clientId: String, token: HttpUrl, revoke: HttpUrl, tokens: Tokens): Account {
        val user = JSONObject(request(Request.Builder().url(origin.resolve("/api/v2/users/me")!!).build(), tokens.access))
        return Account(origin, clientId, token, revoke, user.required("id"), user.required("username"), tokens, user.avatar(origin))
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

    suspend fun refresh(account: Account, refresh: String): Tokens = tokens(account.tokenUrl, FormBody.Builder()
        .add("grant_type", "refresh_token").add("client_id", account.clientId)
        .add("refresh_token", refresh).build())

    private suspend fun tokens(url: HttpUrl, body: FormBody): Tokens {
        val response = JSONObject(http.send(Request.Builder().url(url).post(body).build()))
        require(response.optString("token_type").equals("Bearer", ignoreCase = true))
        return Tokens(response.required("access_token"), response.required("refresh_token"))
    }

    suspend fun revoke(url: HttpUrl, clientId: String, tokens: Tokens) {
        if (tokens.refresh == null) return logOut(url, tokens.access)
        val body = FormBody.Builder().add("token", tokens.refresh).add("client_id", clientId).build()
        http.send(Request.Builder().url(url).post(body).build())
    }

    // Deletes the token on the server, as `coder logout` does. A 401 means that it was already gone.
    private suspend fun logOut(url: HttpUrl, token: String) {
        try {
            request(Request.Builder().url(url).post(FormBody.Builder().build()).build(), token)
        } catch (failure: HttpFailure) {
            if (failure.status != 401) throw failure
        }
    }
}

private fun JSONObject.required(key: String): String =
    (opt(key) as? String)?.takeIf { it.isNotBlank() } ?: throw JSONException(key)

private fun JSONObject.avatar(origin: HttpUrl): RemoteImageSource? = thumbnailSource(opt("avatar_url") as? String, origin)

/** [refresh] is null for a pasted session token: its first 401 ends the session. */
internal class Tokens(val access: String, val refresh: String?)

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
    val host = origin.displayHost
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
                Tokens(data.required("access_token"),
                    if (data.getString("client_id") == pastedClient) null else data.required("refresh_token")), data.avatar(origin))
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

    // Compose finds saved state by the hash of its keys, which the next process has to get too. Equal is still only the same session.
    override fun hashCode() = account.preferenceKey.hashCode()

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
                    val refresh = original.refresh
                    if (refresh == null) {
                        retire()
                        throw SessionExpired()
                    }
                    try {
                        account.tokens = oauth.refresh(account, refresh)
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
                oauth.revoke(account.revokeUrl, account.clientId, account.tokens)
            }
        }
    }

    private suspend fun retire() {
        retired = true
        persist(null)
    }
}
