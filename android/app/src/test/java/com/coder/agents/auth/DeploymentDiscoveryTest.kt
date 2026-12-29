package com.coder.agents.auth

import com.coder.agents.auth.Discovery.Failed
import com.coder.agents.auth.Discovery.Failure
import java.io.IOException
import com.coder.agents.answer
import com.coder.agents.testClient
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DeploymentDiscoveryTest {
    private val host = "coder.example.com:8443"
    private val build = fixture("buildinfo")
    private val loopback = "http://127.0.0.1:3000"
    private val localMetadata = fixture("well-known-oauth-authorization-server")
    private val metadata = localMetadata.replace(loopback, "https://$host")

    private fun fixture(name: String) = requireNotNull(javaClass.getResourceAsStream("/$name/captured-local.json"))
        .bufferedReader().use { it.readText() }

    private val version = JSONObject(build).getString("version")
    private val requests = mutableListOf<String>()
    private var attempt: Discovery.Attempt? = null

    private fun discover(vararg replies: Pair<Int, String>, enteredHost: String = host): Discovery = runBlocking {
        requests.clear()
        val client = testClient { request ->
            requests.add("${request.method} ${request.url}")
            val (code, json) = replies.getOrNull(requests.lastIndex) ?: throw IOException()
            answer(request, code, json)
        }
        when (val result = DeploymentDiscovery(client).check(" $enteredHost/agents?private=ignored#fragment ")) {
            is Failed -> result.copy(attempt = null).also { attempt = result.attempt }
            else -> result
        }
    }

    @Test fun `only sends two GETs to the origin of a pasted address`() {
        val result = discover(200 to build, 200 to metadata)
        result as Discovery.Found
        assertEquals(host, result.host)
        assertEquals(version, result.version)
        assertEquals("https://$host/oauth2/tokens", result.endpoints.token.toString())
        assertEquals(listOf("GET https://$host/api/v2/buildinfo", "GET https://$host/.well-known/oauth-authorization-server"), requests)
    }

    @Test fun `rejects insecure malformed and credential-bearing addresses`() {
        listOf("", "coding", "http://$host", "https://user:pass@$host", "ftp://$host", "a..b", "host.name:65536")
            .forEach { assertNull(it, deploymentOrigin(it)) }
    }

    @Test fun `unsupported builds never request metadata`() {
        val old = JSONObject(build).put("version", "v2.39.9").toString()
        assertEquals(Failed(Failure.Version, host, "v2.39.9"), discover(200 to old))
        assertEquals(1, requests.size)
    }

    @Test fun `provider and registration are separate deployment settings`() {
        val disabled = JSONObject(build).put("oauth2_provider", false).toString()
        assertEquals(Failed(Failure.Provider, host, version), discover(200 to disabled))
        val noRegistration = JSONObject(metadata).apply { remove("registration_endpoint") }
        assertEquals(Failed(Failure.Registration, host, version), discover(200 to build, 200 to noRegistration.toString()))
    }

    @Test fun `a supported deployment takes a session token whatever its OAuth check says`() {
        val origin = deploymentOrigin(host)
        val disabled = JSONObject(build).put("oauth2_provider", false).toString()
        assertEquals(origin, discover(200 to build, 200 to metadata).tokenOrigin)
        assertEquals(origin, discover(200 to disabled).tokenOrigin)
        assertEquals(origin, discover(200 to build, 429 to "{}").tokenOrigin)
        assertEquals(origin, discover(200 to build).tokenOrigin)
        assertNull(discover(200 to JSONObject(build).put("version", "v2.39.9").toString()).tokenOrigin)
        assertNull(discover(200 to "{}").tokenOrigin)
        assertNull(discover().tokenOrigin)
    }

    @Test fun `a loopback issuer behind a tunnel keeps every endpoint on the entered HTTPS origin`() {
        val direct = discover(200 to build, 200 to metadata) as Discovery.Found
        for (issuer in listOf(loopback, "http://localhost:3000", "https://127.4.5.6", "http://[::1]:3000")) {
            val result = discover(200 to build, 200 to localMetadata.replace(loopback, issuer)) as Discovery.Found
            assertEquals(issuer, direct.endpoints.authorization, result.endpoints.authorization)
            assertEquals(issuer, direct.endpoints.register, result.endpoints.register)
            assertEquals(issuer, direct.endpoints.token, result.endpoints.token)
            assertEquals(issuer, direct.endpoints.revoke, result.endpoints.revoke)
        }
    }

    @Test fun `a directly entered loopback host must match the advertised issuer`() {
        val direct = localMetadata.replace(loopback, "https://localhost")
        val found = discover(200 to build, 200 to direct, enteredHost = "localhost") as Discovery.Found
        assertEquals("https://localhost/oauth2/tokens", found.endpoints.token.toString())
        assertEquals(Failed(Failure.NotCoder, "localhost", version),
            discover(200 to build, 200 to localMetadata, enteredHost = "localhost"))
    }

    @Test fun `accepts the advertised issuer and the entered origin with or without a trailing slash`() {
        val direct = discover(200 to build, 200 to metadata) as Discovery.Found
        assertTrue(direct.endpoints.acceptsIssuer(listOf("https://$host")))
        assertTrue(direct.endpoints.acceptsIssuer(listOf("https://$host/")))

        val tunnel = discover(200 to build, 200 to localMetadata) as Discovery.Found
        assertTrue(tunnel.endpoints.acceptsIssuer(listOf(loopback)))
        assertTrue(tunnel.endpoints.acceptsIssuer(listOf("$loopback/")))
        assertTrue(tunnel.endpoints.acceptsIssuer(listOf("https://$host")))
        assertTrue(tunnel.endpoints.acceptsIssuer(listOf("https://$host/")))
    }

    @Test fun `rejects an issuer from another host port or scheme`() {
        val endpoints = (discover(200 to build, 200 to metadata) as Discovery.Found).endpoints
        for (issuer in listOf("https://other.example.com:8443", "https://coder.example.com:9443",
            "http://coder.example.com:8443")) {
            assertFalse(issuer, endpoints.acceptsIssuer(listOf(issuer)))
        }
    }

    @Test fun `rejects malformed empty and repeated issuer values`() {
        val endpoints = (discover(200 to build, 200 to metadata) as Discovery.Found).endpoints
        for (issuer in listOf("not a URL", "")) {
            assertFalse(issuer, endpoints.acceptsIssuer(listOf(issuer)))
        }
        assertFalse(endpoints.acceptsIssuer(listOf("https://$host", "https://$host/")))
    }

    @Test fun `accepts an answer without an issuer when metadata says it is supported`() {
        val requiredMetadata = JSONObject(metadata)
            .put("authorization_response_iss_parameter_supported", true).toString()
        val required = (discover(200 to build, 200 to requiredMetadata) as Discovery.Found).endpoints
        assertTrue(required.acceptsIssuer(emptyList()))
    }

    @Test fun `names another HTTPS issuer without changing the session token origin`() {
        val cases = listOf(
            "https://other.example.com:8443" to "other.example.com:8443",
            "https://coder.example.com:9443" to "coder.example.com:9443",
            "https://other.example.com:8443/sign-in" to "other.example.com:8443",
        )
        for ((issuer, other) in cases) {
            val foreign = localMetadata.replace(loopback, issuer)
            val result = discover(200 to build, 200 to foreign) as Failed
            assertEquals(Failed(Failure.OtherAddress, host, version, other = other), result)
            assertEquals(deploymentOrigin(host), result.tokenOrigin)
            assertEquals(Discovery.Attempt("GET /.well-known/oauth-authorization-server", "HTTP 200"), attempt)
        }
    }

    @Test fun `keeps an HTTP issuer on the entered host as not a deployment`() {
        val insecure = localMetadata.replace(loopback, "http://$host")
        assertEquals(Failed(Failure.NotCoder, host, version), discover(200 to build, 200 to insecure))
    }

    @Test fun `only one unambiguous loopback origin can supply the OAuth paths`() {
        for (other in listOf("localhost.example.com", "127.example.com", "127.0.0.256", "127.0.0", "other.example.com")) {
            val foreign = localMetadata.replace(loopback, "https://$other")
            assertEquals(other, Failed(Failure.OtherAddress, host, version, other = other), discover(200 to build, 200 to foreign))
        }
        for (invalid in listOf("https://$host", "http://127.0.0.1:3001", "http://user@127.0.0.1:3000",
            "$loopback/oauth2/tokens?query", "$loopback/oauth2/tokens#fragment")) {
            val mixed = JSONObject(localMetadata).put("token_endpoint", invalid)
            assertEquals(invalid, Failed(Failure.NotCoder, host, version), discover(200 to build, 200 to mixed.toString()))
        }
    }

    @Test fun `rejects a cleartext token endpoint even on a supported server`() {
        val insecure = JSONObject(metadata).put("token_endpoint", "http://$host/oauth2/tokens")
        assertEquals(Failed(Failure.NotCoder, host, version), discover(200 to build, 200 to insecure.toString()))
    }

    @Test fun `rejects cross-origin endpoints before a client can be registered`() {
        val foreign = JSONObject(metadata).put("registration_endpoint", "https://other.example.com/oauth2/register")
        assertEquals(Failed(Failure.NotCoder, host, version), discover(200 to build, 200 to foreign.toString()))
    }

    @Test fun `an oversized reply is not a network outage`() {
        assertEquals(Failed(Failure.NotCoder, host), discover(200 to "x".repeat(1024 * 1024 + 1)))
    }

    @Test fun `reports throttling separately from malformed and unreachable hosts`() {
        assertEquals(Failed(Failure.RateLimit, host), discover(429 to ""))
        assertEquals(Failed(Failure.NotCoder, host), discover(200 to "<html>"))
        assertEquals(Failed(Failure.Network, host), discover())
    }

    @Test fun `a failure names its last request and how it ended`() {
        discover(200 to build, 404 to "")
        assertEquals(Discovery.Attempt("GET /.well-known/oauth-authorization-server", "HTTP 404"), attempt)
        discover(200 to "<html>")
        assertEquals(Discovery.Attempt("GET /api/v2/buildinfo", "HTTP 200"), attempt)
        discover()
        assertEquals(Discovery.Attempt("GET /api/v2/buildinfo", "IOException"), attempt)
    }

    @Test fun `keeps the deployments signed out of last`() {
        val hosts = (1L..7L).associate { "coder$it.example.com" to it } + ("broken" to "text")
        assertEquals(listOf(7L, 6L, 5L, 4L, 3L), latest(hosts).map { it.second })
    }
}
