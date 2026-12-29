package com.coder.agents.auth

import java.io.IOException
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONException
import org.json.JSONObject

internal fun deploymentOrigin(input: String): HttpUrl? {
    val text = input.trim()
    if (text.isEmpty() || text.startsWith('/') || '\\' in text) return null
    val url = (if ("://" in text) text else "https://$text").toHttpUrlOrNull() ?: return null
    if (!url.isHttps || url.username.isNotEmpty() || url.password.isNotEmpty()) return null
    if (url.host != "localhost" && '.' !in url.host && ':' !in url.host) return null
    if (url.host.split('.').any { it.isEmpty() }) return null
    return url.newBuilder().encodedPath("/").query(null).fragment(null).build()
}

internal sealed interface Discovery {
    data object Editing : Discovery
    data object Checking : Discovery
    data class Found(val host: String, val version: String, val endpoints: Endpoints) : Discovery
    data class Failed(
        val reason: Failure,
        val host: String = "",
        val version: String = "",
        val attempt: Attempt? = null,
        val other: String = "",
    ) : Discovery

    /** The last request of a failed check and how it ended. Neither holds a token, because the check sends none. */
    data class Attempt(val request: String, val result: String)

    /**
     * The deployment a pasted session token can sign in to: any supported Coder, also when its OAuth
     * check failed (DECISIONS O18). A failed check knows the version once build info was read.
     */
    val tokenOrigin: HttpUrl?
        get() = when (this) {
            is Found -> endpoints.origin
            is Failed -> if (version.isEmpty() || reason == Failure.Version) null else deploymentOrigin(host)
            else -> null
        }

    enum class Failure { Address, Network, NotCoder, OtherAddress, Version, Provider, Registration, RateLimit }
}

internal class DeploymentDiscovery(
    private val client: OkHttpClient = coderHttp,
) {
    suspend fun check(input: String): Discovery {
        val origin = deploymentOrigin(input) ?: return Discovery.Failed(Discovery.Failure.Address)
        val host = origin.displayHost
        var path = ""
        var version = ""
        suspend fun fetch(next: String): JSONObject {
            path = next
            return JSONObject(client.send(Request.Builder().url(origin.newBuilder().encodedPath(next).build()).build()))
        }
        fun failed(reason: Discovery.Failure, result: String = "HTTP 200", other: String = "") =
            Discovery.Failed(reason, host, version, Discovery.Attempt("GET $path", result), other)
        return try {
            val build = fetch("/api/v2/buildinfo")
            val advertised = build.getString("version")
            val parts = versionPattern.matchEntire(advertised)?.groupValues
                ?: return failed(Discovery.Failure.NotCoder)
            version = advertised
            val major = parts[1].toIntOrNull() ?: 0
            val minor = parts[2].toIntOrNull() ?: 0
            if (!parts[3].startsWith("devel") && (major < 2 || major == 2 && minor < 40)) {
                return failed(Discovery.Failure.Version)
            }
            if (!build.optBoolean("oauth2_provider")) return failed(Discovery.Failure.Provider)
            val metadata = try {
                fetch("/.well-known/oauth-authorization-server")
            } catch (failure: HttpFailure) {
                if (failure.status == 404) return failed(Discovery.Failure.Provider, "HTTP 404")
                throw failure
            }
            if (metadata.isNull("registration_endpoint")) return failed(Discovery.Failure.Registration)
            val issuer = metadata.getString("issuer").runCatching { oauthUrl() }.getOrNull()
            if (issuer != null && issuer.isHttps && !issuer.isLoopback &&
                (issuer.host != origin.host || issuer.port != origin.port)
            ) {
                val other = issuer.newBuilder().encodedPath("/").build().displayHost
                return failed(Discovery.Failure.OtherAddress, other = other)
            }
            val endpoints = Endpoints.parse(origin, metadata)
            Discovery.Found(host, version, endpoints)
        } catch (failure: HttpFailure) {
            failed(if (failure.status == 429) Discovery.Failure.RateLimit else Discovery.Failure.NotCoder, "HTTP ${failure.status}")
        } catch (_: ResponseTooLarge) {
            failed(Discovery.Failure.NotCoder)
        } catch (failure: IOException) {
            failed(Discovery.Failure.Network, failure.message ?: failure.javaClass.simpleName)
        } catch (_: JSONException) {
            failed(Discovery.Failure.NotCoder)
        }
    }

    private companion object {
        val versionPattern = Regex("""v?(\d+)\.(\d+)\.\d+(?:-([\w.-]+))?(?:\+[\w.-]+)?""")
    }
}

internal data class Endpoints(
    val origin: HttpUrl,
    val authorization: HttpUrl,
    val token: HttpUrl,
    val revoke: HttpUrl,
    val register: HttpUrl,
    private val advertisedIssuer: HttpUrl = origin,
) {
    fun registrationClientUri(value: String) = origin.requireLocalEndpoint(value, advertisedIssuer)

    fun acceptsIssuer(values: List<String>): Boolean {
        if (values.size > 1) return false
        if (values.isEmpty()) return true
        val issuer = values.single().runCatching { oauthUrl() }.getOrNull() ?: return false
        return issuer == origin || issuer == advertisedIssuer
    }

    companion object {
        fun parse(origin: HttpUrl, metadata: JSONObject): Endpoints {
            val issuer = metadata.getString("issuer").oauthUrl()
            // A proxy can expose a Coder whose configured access URL is loopback. Only take
            // paths from that issuer, never send a request to loopback on the phone.
            if (issuer != origin && (origin.isLoopback || !issuer.isLoopback || issuer.encodedPath != "/")) {
                throw JSONException("Issuer mismatch")
            }
            fun endpoint(key: String) = origin.requireLocalEndpoint(metadata.getString(key), issuer)
            return Endpoints(origin, endpoint("authorization_endpoint"), endpoint("token_endpoint"),
                endpoint("revocation_endpoint"), endpoint("registration_endpoint"), issuer)
        }
    }
}

private val HttpUrl.isLoopback: Boolean
    get() {
        if (host == "localhost" || host == "::1") return true
        val octets = host.split('.')
        return octets.size == 4 && octets.first() == "127" && octets.all { it.toUByteOrNull()?.toString() == it }
    }

private fun String.oauthUrl(): HttpUrl {
    val url = toHttpUrlOrNull()
    if (url == null || url.username.isNotEmpty() || url.password.isNotEmpty() ||
        url.fragment != null || url.query != null
    ) throw JSONException("Unexpected OAuth endpoint")
    return url
}

internal fun HttpUrl.requireLocalEndpoint(value: String, issuer: HttpUrl = this): HttpUrl {
    val url = value.oauthUrl()
    if (!isHttps || url.newBuilder().encodedPath("/").build() != issuer) {
        throw JSONException("Unexpected OAuth endpoint")
    }
    return newBuilder().encodedPath(url.encodedPath).build()
}
