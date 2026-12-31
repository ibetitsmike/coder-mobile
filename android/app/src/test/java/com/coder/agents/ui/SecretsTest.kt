package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.conversation.ProviderKeyStatus
import com.coder.agents.conversation.ProviderKeyWrites
import com.coder.agents.conversation.assertBody
import com.coder.agents.conversation.decodeProviderKeys
import com.coder.agents.conversation.providerKey
import com.coder.agents.conversation.providerKeys
import com.coder.agents.conversation.removeProviderKey
import com.coder.agents.conversation.saveProviderKey
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

private val secretsOrigin = "https://coder.example.com".toHttpUrl()
private const val personal = "1e6b8385-494f-4bd4-8d2d-c9d32c1b1b1a"

private fun rows(user: Boolean = false) = """[
    {"provider":{"id":"78339770-90c6-58a2-b446-89d338182bd7","type":"openai-compat","name":"demo",
        "display_name":"Demo models","enabled":true},"has_user_api_key":false,
        "has_provider_api_key":true,"byok_enabled":false},
    {"provider":{"id":"$personal","type":"openai-compat","name":"personal",
        "display_name":"Personal key","enabled":true},"has_user_api_key":$user,
        "has_provider_api_key":false,"byok_enabled":true}]"""

private val secretsModels = """{"providers":[{"id":"$personal","type":"openai-compat",
    "display_name":"Personal key","enabled":true,"available":true}],
    "models":[{"id":"m1","organization_id":"org","ai_provider_id":"$personal","model":"sonnet",
    "display_name":"Sonnet","enabled":true}]}"""

private class Server(
    private var userKey: Boolean,
    private val keyStatus: Int = 200,
    private val keyMessage: String? = null,
    private val putGate: CompletableDeferred<Unit>? = null,
) {
    val reads = mutableListOf<Request>()
    val modelReads = mutableListOf<Request>()
    val writes = mutableListOf<Request>()

    private fun respond(request: Request, body: String, code: Int = 200) = Response.Builder().request(request)
        .protocol(Protocol.HTTP_1_1).code(if (body.isEmpty() && code == 200) 204 else code).message("OK")
        .body(body.toResponseBody()).build()

    fun session(): Session {
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            when {
                path == "/api/v2/users/me/ai-provider-keys" -> {
                    reads.add(request)
                    respond(request, rows(userKey))
                }
                path.startsWith("/api/v2/users/me/ai-provider-keys/") -> {
                    writes.add(request)
                    putGate?.let { gate -> runBlocking { gate.await() } }
                    // A DELETE carries no JSON body.
                    val apiKey = if (request.method == "PUT") request.body?.let { body ->
                        val buffer = okio.Buffer()
                        body.writeTo(buffer)
                        JSONObject(buffer.readUtf8()).optString("api_key").trim()
                    }.orEmpty() else null
                    when {
                        request.method == "DELETE" -> {
                            userKey = false
                            respond(request, "")
                        }
                        keyStatus != 200 -> respond(request,
                            JSONObject().put("message", keyMessage ?: JSONObject.NULL).toString(), keyStatus)
                        else -> {
                            userKey = apiKey.orEmpty().isNotEmpty()
                            respond(request, rows(userKey))
                        }
                    }
                }
                path == "/api/v2/users/me" -> respond(request,
                    """{"id":"u","username":"user","organization_ids":["org"]}""")
                path == "/api/v2/organizations" -> respond(request,
                    """[{"id":"org","name":"Org","is_default":true}]""")
                path == "/api/v2/organizations/org/chats/models" -> {
                    modelReads.add(request)
                    respond(request, secretsModels)
                }
                else -> error("Unexpected $path")
            }
        }.build()
        return Session(Account(secretsOrigin, "client", secretsOrigin, secretsOrigin, "u", "user",
            Tokens("a", "r")), OAuth(client)) {}
    }
}

class SecretsTest {
    private fun fixture(name: String) =
        requireNotNull(javaClass.getResourceAsStream("/demo/$name.json")).bufferedReader().use { it.readText() }

    private fun state(server: Server, scope: CoroutineScope, writes: ProviderKeyWrites = ProviderKeyWrites(scope)) =
        SecretsState(server.session(), writes, text = { id -> "res:$id" })

    // Writes and chips need the decoded rows, so load before acting.
    private suspend fun CoroutineScope.load(state: SecretsState) {
        state.refresh()
        while (state.keys == null) delay(1)
    }

    @Test fun `the provider keys fixture decodes into one disabled shared provider`() {
        val rows = decodeProviderKeys(fixture("provider-keys"))
        assertEquals(1, rows.size)
        val row = rows.single()
        assertEquals("78339770-90c6-58a2-b446-89d338182bd7", row.providerId)
        assertEquals("Demo models", row.title)
        assertEquals(ProviderKeyStatus.Disabled, row.status)
        assertEquals(R.string.secrets_note_disabled, row.noteRes)
        assertFalse(row.byokEnabled)
        assertTrue(row.hasCentralKey)
    }

    @Test fun `a provider id that cannot be part of an address is not a row`() {
        for (id in listOf("", "..", "a/b")) {
            assertThrows(JSONException::class.java) {
                decodeProviderKeys("""[{"provider":{"id":"$id","type":"openai","enabled":true},"byok_enabled":true}]""")
            }
        }
    }

    @Test fun `the status table matches the first condition`() {
        val rows = decodeProviderKeys("""[
            {"provider":{"id":"a","type":"openai","name":"ay","display_name":"","enabled":true},
                "has_user_api_key":true,"has_provider_api_key":true,"byok_enabled":false},
            {"provider":{"id":"b","type":"openai","name":"bee","display_name":"Bee","enabled":true},
                "has_user_api_key":true,"has_provider_api_key":true,"byok_enabled":true},
            {"provider":{"id":"c","type":"chatgpt","name":"cee","display_name":"","enabled":true},
                "has_user_api_key":false,"has_provider_api_key":true,"byok_enabled":true},
            {"provider":{"id":"d","type":"anthropic","name":"dee","display_name":"","enabled":true},
                "has_user_api_key":false,"has_provider_api_key":false,"byok_enabled":true}]""")
        assertEquals(listOf(ProviderKeyStatus.Disabled, ProviderKeyStatus.Saved,
            ProviderKeyStatus.Shared, ProviderKeyStatus.None), rows.map { it.status })
        assertEquals(listOf(R.string.secrets_note_disabled, null, R.string.secrets_note_shared,
            R.string.secrets_note_none), rows.map { it.noteRes })
        // The web titles a panel with display_name || type, never provider.name
        // (queries/chats.ts:2934, AgentSettingsAPIKeysPageView.tsx:126).
        assertEquals("Bee", rows[1].title)
        assertEquals("chatgpt", rows[2].title)
        assertEquals("anthropic", rows[3].title)
    }

    @Test fun `save trims the key into a PUT body and remove sends DELETE`() {
        // Trimming happens before the request; the state test covers it.
        val put = secretsOrigin.saveProviderKey(personal, "sk-key")
        assertEquals("PUT", put.method)
        assertEquals("https://coder.example.com/api/v2/users/me/ai-provider-keys/$personal", put.url.toString())
        put.assertBody("""{"api_key":"sk-key"}""")
        val delete = secretsOrigin.removeProviderKey(personal)
        assertEquals("DELETE", delete.method)
        assertEquals("https://coder.example.com/api/v2/users/me/ai-provider-keys/$personal", delete.url.toString())
        // OkHttp sends an empty body for a bodyless DELETE.
        delete.assertBody("")
        try {
            secretsOrigin.providerKey("bad/id")
            throw AssertionError("expected a resource id rejection")
        } catch (_: IllegalArgumentException) {
        }
        assertEquals("https://coder.example.com/api/v2/users/me/ai-provider-keys", secretsOrigin.providerKeys().toString())
    }

    @Test fun `a save refreshes keys and models, counts as a change and clears the draft`() = runTest {
        val server = Server(userKey = false)
        val writes = ProviderKeyWrites(this)
        val state = state(server, this, writes)
        load(state)
        state.drafts[personal] = "  sk-key \n"
        state.save(personal)
        assertTrue(state.busy(personal))
        // The write also refetches the key list and every model list.
        while (writes.version == 0 || server.reads.size < 2 || server.modelReads.size < 2) delay(1)
        assertEquals("res:${R.string.secrets_saved}", state.toast)
        assertFalse(state.drafts.containsKey(personal))
        assertFalse(state.busy(personal))
        assertEquals("PUT", server.writes.single().method)
        server.writes.single().assertBody("""{"api_key":"sk-key"}""")
        assertEquals(2, server.reads.size)
        assertEquals(2, server.modelReads.size)
        val row = state.keys.orEmpty().find { it.providerId == personal }!!
        // The catalog lands after its request returns, so wait for the chips.
        while (state.enabledModels(row).isEmpty()) delay(1)
        assertEquals(listOf("Sonnet"), state.enabledModels(row).map { it.label })
        assertFalse(state.canSave(row))
    }

    @Test fun `a failed save keeps the draft and prefers the server message`() = runTest {
        val server = Server(userKey = false, keyStatus = 400, keyMessage = "Invalid key")
        val state = state(server, this)
        load(state)
        state.drafts[personal] = "sk-key"
        state.save(personal)
        while (state.busy(personal)) delay(1)
        assertEquals("Invalid key", state.error(personal))
        assertEquals("sk-key", state.drafts[personal])
        assertNull(state.toast)
        // A failure without a message falls back to the string.
        val other = state(Server(userKey = false, keyStatus = 500), this)
        load(other)
        other.drafts[personal] = "sk-key"
        other.save(personal)
        while (other.busy(personal)) delay(1)
        assertEquals("res:${R.string.secrets_save_failed}", other.error(personal))
        assertEquals("sk-key", other.drafts[personal])
    }

    @Test fun `remove asks the state only for a stored key and refreshes after the delete`() = runTest {
        val server = Server(userKey = true)
        val writes = ProviderKeyWrites(this)
        val state = state(server, this, writes)
        state.refresh()
        while (state.keys == null) delay(1)
        val row = state.keys.orEmpty().find { it.providerId == personal }!!
        assertTrue(state.canRemove(row))
        state.drafts[personal] = "draft"
        state.remove(personal)
        // The state assigns keys before it fetches models, so model reads
        // prove the refetched list landed.
        while (writes.version == 0 || server.reads.size < 2 || server.modelReads.size < 2) delay(1)
        assertEquals("res:${R.string.secrets_removed}", state.toast)
        assertFalse(state.drafts.containsKey(personal))
        assertEquals("DELETE", server.writes.single().method)
        // Refresh after the write shows the key is gone.
        assertFalse(state.keys.orEmpty().find { it.providerId == personal }!!.hasUserKey)
    }

    @Test fun `only a successful write counts as a key change`() = runTest {
        val writes = ProviderKeyWrites(this)
        suspend fun save(server: Server) {
            val state = SecretsState(server.session(), writes, text = { "" })
            load(state)
            state.drafts[personal] = "sk-key"
            state.save(personal)
            while (state.busy(personal)) delay(1)
        }
        save(Server(userKey = false, keyStatus = 400))
        assertEquals(0, writes.version)
        save(Server(userKey = false))
        assertEquals(1, writes.version)
    }

    @Test fun `clearing secrets drops drafts and notes`() = runTest {
        val state = state(Server(userKey = false), this)
        state.drafts[personal] = "sk-key"
        state.clearSecrets()
        assertTrue(state.drafts.isEmpty())
        assertNull(state.error(personal))
    }

    @Test fun `a late answer for an abandoned session never touches the new one`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val old = Server(userKey = false, putGate = gate)
        val oldWrites = ProviderKeyWrites(this)
        val oldState = state(old, this, oldWrites)
        load(oldState)
        oldState.drafts[personal] = "sk-key"
        oldState.save(personal)
        // The account switches while the write waits; the new account's state stays empty.
        val fresh = Server(userKey = false)
        val freshState = state(fresh, this)
        gate.complete(Unit)
        while (oldWrites.version == 0 || old.reads.size < 2 || old.modelReads.size < 2) delay(1)
        assertTrue(oldState.keys.orEmpty().find { it.providerId == personal }!!.hasUserKey)
        assertNull(freshState.keys)
        assertTrue(fresh.reads.isEmpty() && fresh.modelReads.isEmpty() && fresh.writes.isEmpty())
    }
}
