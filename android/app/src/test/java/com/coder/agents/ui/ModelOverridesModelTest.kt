package com.coder.agents.ui

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import com.coder.agents.conversation.Organization
import com.coder.agents.conversation.OverrideValues
import com.coder.agents.conversation.overrideExplore
import com.coder.agents.conversation.overrideGeneral
import com.coder.agents.conversation.overrideModeChatDefault
import com.coder.agents.conversation.overrideModeDeploymentDefault
import com.coder.agents.conversation.overrideModeModel
import com.coder.agents.conversation.overrideRoot
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelOverridesModelTest {
    private val expired = AtomicInteger()
    // Rows for all three contexts; the organization defaults differ per context.
    private var overridesBody =
        """{"enabled":true,
        "root":{"context":"root","mode":"model","model_config_id":"deep","reasoning_effort":"low","is_set":true},
        "general":{"context":"general","mode":"deployment_default","model_config_id":"","is_set":true},
        "explore":{"context":"explore","mode":"deployment_default","model_config_id":"","is_set":false},
        "deployment_defaults":{"general":{"context":"general","model_config_id":"giant"},
        "explore":{"context":"explore","model_config_id":""}}}"""
    private var modelsBody = catalog()
    private var saves = 0
    private var overridesGets = AtomicInteger()
    private val updates = mutableListOf<Pair<String, JSONObject>>()
    private var updateStatus = 204
    private var updateBody = ""
    private var refreshStatus = 400

    private fun catalog(unavailableProvider: Boolean = false, noModels: Boolean = false): String {
        val models = JSONArray()
        if (!noModels) {
            models.put(JSONObject("""{"id":"deep","organization_id":"a","enabled":true,"model":"Deep",
                "display_name":"Deep R1","ai_provider_id":"p","reasoning_efforts":["low","medium"],
                "default_reasoning_effort":"medium","is_default":true}"""))
            models.put(JSONObject("""{"id":"giant","organization_id":"a","enabled":true,"model":"Giant",
                "ai_provider_id":"p"}"""))
            models.put(JSONObject("""{"id":"lost","organization_id":"a","enabled":true,"model":"Lost",
                "ai_provider_id":"q"}"""))
        }
        return """{"providers":[{"id":"p","available":true,"enabled":true,"type":"anthropic",
            "display_name":"Anthropic"},{"id":"q","available":$unavailableProvider,"enabled":true,
            "type":"openai","display_name":"OpenAI"}],"models":$models}"""
    }

    private fun model(drafts: Map<String, OverrideValues> = emptyMap()): ModelOverridesModel {
        val origin = "https://coder.example.com".toHttpUrl()
        val account = Account(origin, "client", origin, origin, "user", "tester", Tokens("auth", "refresh"))
        val oauth = OAuth(OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            val (status, response) = when {
                path.endsWith("/chats/models") -> 200 to modelsBody
                path.endsWith("/model-overrides") && request.method == "GET" -> {
                    overridesGets.incrementAndGet()
                    200 to overridesBody
                }
                request.method == "PUT" && path.endsWith("/model-overrides/root") -> {
                    updates.add("root" to request.Body())
                    updateStatus to updateBody
                }
                request.method == "PUT" && path.endsWith("/model-overrides/general") -> {
                    updates.add("general" to request.Body())
                    updateStatus to updateBody
                }
                request.method == "PUT" && path.endsWith("/model-overrides/explore") -> {
                    updates.add("explore" to request.Body())
                    updateStatus to updateBody
                }
                // The token refresh endpoint; a failure retires the session.
                request.method == "POST" -> refreshStatus to ""
                else -> 404 to ""
            }
            Response.Builder().request(request).code(status).protocol(Protocol.HTTP_1_1).message("")
                .body(response.toResponseBody()).build()
        }.build())
        val session = Session(account, oauth) {}
        val organizations = listOf(Organization("a", "One", true), Organization("b", "Two", false))
        return ModelOverridesModel(session, organizations.first(), organizations, { expired.incrementAndGet() }, drafts) { saves++ }
    }

    @Test fun `load fetches rows and models and options keep available providers`() = runBlocking {
        val model = model()
        assertTrue(model.isLoading)
        assertTrue(model.isDisabled(overrideRoot))
        model.load()
        assertFalse(model.isLoading)
        // Provider q is unavailable, so "lost" is not a choice though it may be described.
        assertEquals(listOf("deep", "giant"), model.modelOptions.map { it.id })
        assertEquals(OverrideValues(overrideModeModel, "deep", "low"), model.savedValues(overrideRoot))
        assertEquals(OverrideValues(overrideModeDeploymentDefault, "", ""), model.savedValues(overrideGeneral))
        assertEquals(OverrideValues(overrideModeDeploymentDefault, "", ""), model.values(overrideExplore))
        assertEquals("deep", model.selection(overrideRoot))
        assertTrue(model.overridesEnabled)
    }

    @Test fun `select drafts a default mode a model with effort and deduplicates`() = runBlocking {
        val model = model().also { it.load() }
        model.select(overrideRoot, overrideModeChatDefault)
        assertEquals(OverrideValues(overrideModeChatDefault, "", ""), model.values(overrideRoot))
        assertEquals(overrideModeChatDefault, model.selection(overrideRoot))
        assertTrue(model.canSave(overrideRoot))
        model.select(overrideRoot, "deep")
        // The model's default effort fills in until the picker changes it.
        assertEquals(OverrideValues(overrideModeModel, "deep", "medium"), model.values(overrideRoot))
        model.selectEffort(overrideRoot, "low")
        assertEquals(OverrideValues(overrideModeModel, "deep", "low"), model.values(overrideRoot))
        // Equal to the saved values, the draft drops.
        assertFalse(model.canSave(overrideRoot))
        assertTrue(model.drafts.isEmpty())
        assertNull(model.reasoningEffort(overrideGeneral))
        assertEquals(emptyList<String>(), model.reasoningEfforts(overrideGeneral))
        // Effort changes only a model selection.
        model.select(overrideRoot, "deep")
        model.select(overrideRoot, overrideModeDeploymentDefault)
        model.selectEffort(overrideRoot, "high")
        assertEquals(OverrideValues(overrideModeDeploymentDefault, "", ""), model.values(overrideRoot))
        // Unknown ids and unavailable models do not draft.
        model.select(overrideRoot, "nope")
        model.select(overrideRoot, "lost")
        assertEquals(OverrideValues(overrideModeDeploymentDefault, "", ""), model.values(overrideRoot))
    }

    @Test fun `disabled gating covers loading off overrides and missing rows`() = runBlocking {
        val model = model().also { it.load() }
        assertFalse(model.isDisabled(overrideRoot))
        overridesBody = """{"enabled":false}"""
        val disabled = model().also { it.load() }
        assertFalse(disabled.overridesEnabled)
        assertTrue(disabled.isDisabled(overrideRoot))
        // A context without a saved row stays off until its response arrives.
        overridesBody = """{"enabled":true}"""
        val sparse = model().also { it.load() }
        assertTrue(sparse.isDisabled(overrideExplore))
        assertTrue(sparse.isDisabled(overrideGeneral))
        assertNull(sparse.overrides?.general)
    }

    @Test fun `default options describe organization defaults and the chat default`() = runBlocking {
        val model = model().also { it.load() }
        assertEquals(listOf(overrideModeChatDefault), model.defaultOptions(overrideRoot).map { it.mode })
        assertEquals(listOf(overrideModeDeploymentDefault, overrideModeChatDefault),
            model.defaultOptions(overrideGeneral).map { it.mode })
        // Root chat default comes from the catalog's default model.
        val rootDefault = model.defaultOptions(overrideRoot).single()
        assertFalse(rootDefault.organization)
        assertEquals("Deep R1", (rootDefault.description as ModelOverridesModel.DefaultDescription.Model).label)
        // General's organization default names the saved default's label.
        val generalDefault = model.defaultOptions(overrideGeneral).first()
        assertTrue(generalDefault.organization)
        assertEquals("Giant", (generalDefault.description as ModelOverridesModel.DefaultDescription.Model).label)
        // A blank organization default falls back to the chat default.
        assertEquals(ModelOverridesModel.DefaultDescription.ChatDefaultFallback,
            model.defaultOptions(overrideExplore).first().description)
        // An unknown organization default is described as unavailable.
        overridesBody = overridesBody.replace("\"giant\"", "\"ghost\"")
        val renamed = model().also { it.load() }
        assertTrue(renamed.defaultOptions(overrideGeneral).first()
            .description is ModelOverridesModel.DefaultDescription.Unavailable)
        // Without a defaults entry the description is still loading.
        overridesBody = """{"enabled":true}"""
        val empty = model().also { it.load() }
        assertEquals(ModelOverridesModel.DefaultDescription.Loading,
            empty.defaultOptions(overrideGeneral).first().description)
        // Non root contexts describe the current chat model.
        assertEquals(ModelOverridesModel.DefaultDescription.CurrentChatModel,
            model.defaultOptions(overrideGeneral)[1].description)
    }

    @Test fun `a missing catalog default describes the model definition default`() = runBlocking {
        modelsBody = catalog().replace("\"is_default\":true", "\"is_default\":false")
        val model = model().also { it.load() }
        assertTrue(model.defaultOptions(overrideRoot).single()
            .description is ModelOverridesModel.DefaultDescription.ModelDefinitionDefault)
    }

    @Test fun `placeholders flag invalid organization defaults and unavailable models`() = runBlocking {
        val model = model().also { it.load() }
        assertEquals(ModelOverridesModel.Placeholder.Select, model.placeholder(overrideGeneral))
        // A saved root deployment_default is invalid on the web too.
        overridesBody = """{"enabled":true,"root":{"mode":"deployment_default","is_set":true}}"""
        val invalid = model().also { it.load() }
        assertEquals(ModelOverridesModel.Placeholder.InvalidOrganizationDefault,
            invalid.placeholder(overrideRoot))
        assertTrue(invalid.showsInvalidRootDeploymentDefault(overrideRoot))
        // A saved model on an unavailable provider keeps its label but is not a choice.
        overridesBody = overridesBody.replace("\"deployment_default\"", "\"model\"")
            .replace("\"is_set\":true}", "\"is_set\":true,\"model_config_id\":\"lost\"}")
        val missing = model().also { it.load() }
        assertEquals(ModelOverridesModel.Placeholder.Unavailable("lost", "Lost"), missing.placeholder(overrideRoot))
        assertTrue(missing.showsUnavailableSavedModel(overrideRoot))
        assertFalse(missing.canSave(overrideRoot))
        // An id the catalog dropped entirely has no label to show.
        overridesBody = overridesBody.replace("\"lost\"", "\"ghost\"")
        val nameless = model().also { it.load() }
        assertEquals(ModelOverridesModel.Placeholder.Unavailable("ghost", null), nameless.placeholder(overrideRoot))
    }

    @Test fun `no models and loading models notices`() = runBlocking {
        modelsBody = catalog(noModels = true)
        val model = model()
        assertTrue(model.showsLoadingModels(overrideRoot))
        assertFalse(model.showsNoModelsNotice)
        model.load()
        assertTrue(model.showsNoModelsNotice)
        assertTrue(model.modelOptions.isEmpty())
    }

    @Test fun `a failed model list leaves the defaults usable and can be retried`() = runBlocking {
        modelsBody = "not json"
        val model = model().also { it.load() }
        assertTrue(model.modelsFailed)
        assertFalse(model.isLoading)
        // Nothing is known about the saved model, so it is not called unavailable.
        assertFalse(model.showsUnavailableSavedModel(overrideRoot))
        model.select(overrideRoot, overrideModeChatDefault)
        assertTrue(model.canSave(overrideRoot))
        modelsBody = catalog()
        model.retry()
        assertFalse(model.modelsFailed)
        assertTrue(model.modelOptions.isNotEmpty())
    }

    @Test fun `restored edits stay until they are saved`() = runBlocking {
        val edit = OverrideValues(overrideModeModel, "giant", "")
        val model = model(mapOf(overrideGeneral to edit)).also { it.load() }
        assertEquals(edit, model.values(overrideGeneral))
        assertEquals("deep", model.selection(overrideRoot))
        model.save(overrideGeneral)
        assertEquals(1, saves)
        assertTrue(model.drafts.isEmpty())
        updateStatus = 500
        model.select(overrideGeneral, overrideModeChatDefault)
        model.save(overrideGeneral)
        assertEquals(1, saves)
    }

    @Test fun `save puts the row updates state and refetches`() = runBlocking {
        val model = model().also { it.load() }
        model.select(overrideRoot, "deep")
        model.save(overrideRoot)
        assertEquals(1, updates.size)
        val (context, body) = updates.single()
        assertEquals(overrideRoot, context)
        assertEquals(overrideModeModel, body.getString("mode"))
        assertEquals("deep", body.getString("model_config_id"))
        assertEquals("medium", body.getString("reasoning_effort"))
        // Optimistic state, then a silent refetch that agrees.
        assertNull(model.drafts[overrideRoot])
        assertEquals(overrideRoot, model.savedContext)
        assertNull(model.saveFailure)
        assertEquals(2, overridesGets.get())
        // The refetch returns the server's state for the row.
        assertEquals(OverrideValues(overrideModeModel, "deep", "low"), model.savedValues(overrideRoot))
        assertFalse(model.saving)
        // A default mode save carries no effort.
        model.select(overrideRoot, overrideModeChatDefault)
        model.save(overrideRoot)
        val second = updates.last().second
        assertEquals(overrideModeChatDefault, second.getString("mode"))
        assertEquals("", second.getString("model_config_id"))
        assertFalse(second.has("reasoning_effort"))
    }

    @Test fun `save refuses while disabled or without a change`() = runBlocking {
        val model = model()
        model.save(overrideRoot)
        assertTrue(updates.isEmpty())
        model.load()
        // The saved values are already what the picker would pick.
        model.select(overrideRoot, "deep")
        model.selectEffort(overrideRoot, "low")
        model.save(overrideRoot)
        assertTrue(updates.isEmpty())
        assertFalse(model.saving)
    }

    @Test fun `a failed save surfaces the message and keeps the draft`() = runBlocking {
        val model = model().also { it.load() }
        updateStatus = 400
        updateBody = """{"message":"Nope"}"""
        model.select(overrideRoot, "deep")
        model.save(overrideRoot)
        assertEquals(overrideRoot to "Nope", model.saveFailure)
        assertNull(model.savedContext)
        assertEquals(OverrideValues(overrideModeModel, "deep", "medium"), model.values(overrideRoot))
        assertFalse(model.saving)
        // Without a message the failure carries no detail.
        updateBody = ""
        model.save(overrideRoot)
        assertEquals(overrideRoot to null, model.saveFailure)
    }

    @Test fun `a confirmed save keeps its values when the silent refetch fails`() = runBlocking {
        val model = model().also { it.load() }
        // The refetch body arrives broken; the confirmed save still stands.
        overridesBody = "not json"
        model.select(overrideRoot, "deep")
        model.save(overrideRoot)
        assertEquals(2, overridesGets.get())
        assertEquals(OverrideValues(overrideModeModel, "deep", "medium"), model.savedValues(overrideRoot))
        assertNull(model.saveFailure)
        assertFalse(model.overridesFailed)
    }

    @Test fun `session expiry calls onExpired`() = runBlocking {
        val model = model().also { it.load() }
        updateStatus = 401
        model.select(overrideRoot, "deep")
        model.save(overrideRoot)
        assertEquals(1, expired.get())
    }
}

private fun Request.Body(): JSONObject {
    val buffer = Buffer()
    body!!.writeTo(buffer)
    return JSONObject(buffer.readUtf8())
}
