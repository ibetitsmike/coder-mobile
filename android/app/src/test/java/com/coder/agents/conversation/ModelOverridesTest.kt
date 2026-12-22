package com.coder.agents.conversation

import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.json.JSONObject

class ModelOverridesTest {
    private val host = "https://coder.example.com"
    private val requests = ModelOverridesRequests(host.toHttpUrl())

    private fun fixture(context: String, mode: String, model: String = "", effort: String? = null,
        isSet: Boolean = mode == "model") = buildString {
        append("\"$context\":{\"context\":\"$context\",\"mode\":\"$mode\",\"model_config_id\":\"$model\"")
        if (effort != null) append(",\"reasoning_effort\":\"$effort\"")
        append(",\"is_set\":$isSet}")
    }

    private fun overrides(
        enabled: Boolean = true,
        root: String = fixture("root", "chat_default"),
        general: String = fixture("general", "deployment_default"),
        explore: String = fixture("explore", "deployment_default"),
        defaults: String = """{"general":{"context":"general","model_config_id":"deep"},"explore":{"context":"explore","model_config_id":""}}""",
    ) = """{"enabled":$enabled,$root,$general,$explore,"deployment_defaults":$defaults}"""

    @Test fun `the response decodes rows defaults and the flag`() {
        val parsed = parsePersonalOverrides(overrides(root = fixture("root", "model", "fast", "high")))
        assertTrue(parsed.enabled)
        assertEquals(PersonalOverride("model", "fast", "high", true), parsed.root)
        assertEquals(PersonalOverride("deployment_default", "", null, false), parsed.general)
        assertEquals(PersonalOverride("deployment_default", "", null, false), parsed.explore)
        assertEquals(mapOf("general" to "deep", "explore" to ""), parsed.deploymentDefaults)
        assertEquals(parsed.root, parsed["root"])
        assertNull(parsed["future"])
    }

    @Test fun `a blank effort and missing defaults decode without failing`() {
        val parsed = parsePersonalOverrides("""{"enabled":false,"root":{"mode":"future","model_config_id":"m",
            "reasoning_effort":"","is_set":true},"general":{"mode":"model","model_config_id":"x","is_set":true}}""")
        assertFalse(parsed.enabled)
        assertEquals("future", parsed.root?.mode)
        assertNull(parsed.root?.reasoningEffort)
        assertEquals(PersonalOverride("model", "x", null, true), parsed.general)
        assertNull(parsed.explore)
        assertEquals(emptyMap<String, String>(), parsed.deploymentDefaults)
    }

    @Test fun `saved values keep an unknown mode and blank a default model`() {
        assertEquals(OverrideValues("chat_default", "", ""), savedOverrideValues(null, overrideRoot))
        assertEquals(OverrideValues("deployment_default", "", ""), savedOverrideValues(null, overrideExplore))
        assertEquals(OverrideValues("model", "fast", "high"),
            savedOverrideValues(parsePersonalOverrides(overrides(root = fixture("root", "model", "fast", "high"))).root, overrideRoot))
        // The web keeps overrideData.mode as saved, with no model or effort.
        assertEquals(OverrideValues("future", "", ""),
            savedOverrideValues(PersonalOverride("future", "m", "low", true), overrideRoot))
        assertEquals(OverrideValues("chat_default", "", ""),
            savedOverrideValues(PersonalOverride("chat_default", "m", "low", false), overrideRoot))
    }

    @Test fun `default modes follow the context`() {
        assertEquals(listOf("chat_default"), defaultOverrideModes(overrideRoot))
        assertEquals(listOf("deployment_default", "chat_default"), defaultOverrideModes(overrideGeneral))
        assertEquals("chat_default", defaultOverrideMode(overrideRoot))
        assertEquals("deployment_default", defaultOverrideMode(overrideGeneral))
    }

    @Test fun `the update request rides the context path with the body the web sends`() = runTest {
        val put = requests.update("org", overrideRoot, OverrideValues("model", "fast", "high"))
        assertEquals("PUT", put.method)
        assertEquals("$host/api/v2/organizations/org/members/me/chats/model-overrides/root", put.url.toString())
        put.assertBody("""{"mode":"model","model_config_id":"fast","reasoning_effort":"high"}""")
        assertEquals(JSONObject("""{"mode":"model","model_config_id":"fast","reasoning_effort":"high"}""").toString(),
            overrideUpdateBody(OverrideValues("model", "fast", "high")).toString())
        assertEquals(JSONObject("""{"mode":"chat_default","model_config_id":""}""").toString(),
            overrideUpdateBody(OverrideValues("chat_default", "", "")).toString())

        val modelWithoutEffort = requests.update("org", overrideGeneral, OverrideValues("model", "deep", ""))
        modelWithoutEffort.assertBody("""{"mode":"model","model_config_id":"deep"}""")

        val chatDefault = requests.update("org", overrideRoot, OverrideValues("chat_default", "", ""))
        chatDefault.assertBody("""{"mode":"chat_default","model_config_id":""}""")

        val deploymentDefault = requests.update("org", overrideExplore, OverrideValues("deployment_default", "", ""))
        deploymentDefault.assertBody("""{"mode":"deployment_default","model_config_id":""}""")

        assertThrows(IllegalArgumentException::class.java) { requests.update("../x", overrideRoot, OverrideValues("model", "m", "")) }
        assertThrows(IllegalArgumentException::class.java) { requests.update("org", "future", OverrideValues("model", "m", "")) }
    }

    @Test fun `the read path matches the new chat one`() {
        assertEquals(NewChatRequests(host.toHttpUrl()).overrides("org").toString(), requests.overrides("org").toString())
        assertThrows(IllegalArgumentException::class.java) { requests.overrides("a/b") }
    }
}
