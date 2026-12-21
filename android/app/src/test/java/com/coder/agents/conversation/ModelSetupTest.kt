package com.coder.agents.conversation

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelSetupTest {
    private val host = "https://coder.example.com:8443"
    private val origin = host.toHttpUrl()
    private val requests = mutableListOf<Request>()
    private val empty = ModelCatalog.decode("""{"models":[],"providers":[{"id":"a","available":true},
        {"id":"b","available":true},{"id":"c","available":false}]}""", "o")

    private fun session(
        permission: String = """{"editDeploymentConfig":true}""",
        providers: String = "[]",
        organizations: String = "[]",
    ): Session {
        val oauth = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            requests.add(request)
            val result = when (request.url.encodedPath) {
                "/api/v2/authcheck" -> permission
                "/api/v2/ai/providers" -> providers
                "/api/v2/organizations" -> organizations
                else -> error("Unexpected request")
            }
            Response.Builder().request(request).code(if (result.isEmpty()) 503 else 200).protocol(Protocol.HTTP_1_1)
                .message("").body(result.toResponseBody()).build()
        }.build())
        return Session(Account(origin, "client", origin, origin, "user", "tester", Tokens("auth", "refresh")), oauth) {}
    }

    @Test fun `provider requests require an explicit grant and member setup does not read admin state`() = runBlocking {
        assertEquals(ModelSetup.Member, session("""{"editDeploymentConfig":false}""").modelSetup(empty, "o"))
        val permission = requests.single()
        assertEquals("POST", permission.method)
        assertEquals("$host/api/v2/authcheck", permission.url.toString())
        permission.assertBody("""{"checks":{"editDeploymentConfig":{"object":{"resource_type":"deployment_config"},"action":"update"}}}""")
        for (body in listOf("", "{}", "bad", """{"editDeploymentConfig":"true"}""")) {
            assertNull(session(body).modelSetup(empty, "o"))
        }
        assertEquals(5, requests.size)
    }

    @Test fun `only enabled provider IDs in the available catalog count and links use the name not the label`() = runBlocking {
        val result = session(providers = """[{"id":"a","enabled":true},{"id":"b","enabled":false},
            {"id":"c","enabled":true},{"id":"other","enabled":true}]""",
            organizations = """[{"id":"other","name":"first"},{"id":"o","name":"team","display_name":"Demo"}]""")
            .modelSetup(empty, "o") as ModelSetup.Admin
        assertEquals(1, result.providerCount)
        assertEquals("GET", requests[1].method)
        assertEquals("$host/api/v2/ai/providers", requests[1].url.toString())
        assertEquals("$host/ai/settings/providers", result.providers.toString())
        assertEquals("$host/ai/settings/models?org=team", result.models.toString())
        assertEquals("$host/agents/settings/api-keys", origin.apiKeys.toString())
    }

    @Test fun `reuse a known organization and fall back to the models page when no name resolves`() = runBlocking {
        val known = session().modelSetup(empty, "o", "team&two") as ModelSetup.Admin
        assertEquals("$host/ai/settings/models?org=team%26two", known.models.toString())
        assertEquals(2, requests.size)
        val unknown = session(organizations = "").modelSetup(empty, "o") as ModelSetup.Admin
        assertEquals(0, unknown.providerCount)
        assertEquals("$host/ai/settings/models", unknown.models.toString())
        assertNull(session(providers = "").modelSetup(empty, "o"))
        assertNull(session(providers = "[{}]").modelSetup(empty, "o"))
    }

    @Test fun `unsupported types are normalized but provider display names remain literal and ordered`() {
        fun catalog(enabled: Boolean) = ModelCatalog.decode("""{"providers":[
            {"id":"a","enabled":true,"type":" AbC "}, {"id":"b","enabled":$enabled,"type":"other","available":false}],
            "unsupported_providers":[{"provider":"abc","display_name":" <A> & B "},{"provider":" xyz ","display_name":" "}],
            "models":[]}""", "o")
        assertEquals(listOf("<A> & B", "xyz"), catalog(false).unsupportedProviders)
        assertTrue(catalog(true).unsupportedProviders.isEmpty())
    }

    @Test fun `personal key help needs configured models and no usable options`() {
        fun catalog(models: String, reason: String) = ModelCatalog.decode("""{"providers":[
            {"id":"a","enabled":true,"type":"a","available":false,"unavailable_reason":"$reason"}],
            "models":$models}""", "o")
        val needsKey = catalog("[{}]", "user_api_key_required")
        assertTrue(needsKey.showKeyHelp)
        assertFalse(needsKey.copy(options = listOf(ChatModel("m", "M", "b", "B", emptyList(), null))).showKeyHelp)
        assertFalse(catalog("[]", "user_api_key_required").showKeyHelp)
        assertFalse(catalog("[{}]", "other").showKeyHelp)
    }
}
