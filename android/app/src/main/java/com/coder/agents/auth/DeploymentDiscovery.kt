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
    data class Failed(val reason: Failure, val host: String = "", val version: String = "") : Discovery

    enum class Failure { Address, Network, NotCoder, Version, Provider, Registration, RateLimit }
}

internal class DeploymentDiscovery(
    private val client: OkHttpClient = coderHttp,
) {
    suspend fun check(input: String): Discovery {
        val origin = deploymentOrigin(input) ?: return Discovery.Failed(Discovery.Failure.Address)
        val host = origin.toString().removePrefix("https://").removeSuffix("/")
        return try {
            val build = fetch(origin, "/api/v2/buildinfo")
            val version = build.getString("version")
            val parts = versionPattern.matchEntire(version)?.groupValues
                ?: return Discovery.Failed(Discovery.Failure.NotCoder, host)
            val major = parts[1].toIntOrNull() ?: 0
            val minor = parts[2].toIntOrNull() ?: 0
            if (!parts[3].startsWith("devel") && (major < 2 || major == 2 && minor < 40)) {
                return Discovery.Failed(Discovery.Failure.Version, host, version)
            }
            if (!build.optBoolean("oauth2_provider")) return Discovery.Failed(Discovery.Failure.Provider, host)
            val metadata = try {
                fetch(origin, "/.well-known/oauth-authorization-server")
            } catch (failure: HttpFailure) {
                if (failure.status == 404) return Discovery.Failed(Discovery.Failure.Provider, host)
                throw failure
            }
            if (metadata.isNull("registration_endpoint")) return Discovery.Failed(Discovery.Failure.Registration, host)
            val endpoints = Endpoints.parse(origin, metadata)
            Discovery.Found(host, version, endpoints)
        } catch (failure: HttpFailure) {
            Discovery.Failed(if (failure.status == 429) Discovery.Failure.RateLimit else Discovery.Failure.NotCoder, host)
        } catch (_: ResponseTooLarge) {
            Discovery.Failed(Discovery.Failure.NotCoder, host)
        } catch (_: IOException) {
            Discovery.Failed(Discovery.Failure.Network, host)
        } catch (_: JSONException) {
            Discovery.Failed(Discovery.Failure.NotCoder, host)
        }
    }

    private suspend fun fetch(origin: HttpUrl, path: String) = JSONObject(
        client.send(Request.Builder().url(origin.newBuilder().encodedPath(path).build()).build()),
    )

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
