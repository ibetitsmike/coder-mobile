package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class SpawnModelTest {
    private val host = "https://coder.example.com:8443"

    private fun body(
        id: String? = "m1",
        displayName: String? = " GPT X ",
        name: String = "gpt-x",
        default: String? = null,
        max: String? = null,
    ): String {
        val json = JSONObject()
        id?.let { json.put("id", it) }
        json.put("model", name)
        displayName?.let { json.put("display_name", it) }
        if (default != null || max != null) {
            val effort = JSONObject()
            default?.let { effort.put("default", it) }
            max?.let { effort.put("max", it) }
            json.put("model_config", JSONObject().put("reasoning_effort", effort))
        }
        return json.toString()
    }

    @Test fun `wire resolves the single model endpoint under the organization`() {
        assertEquals("$host/api/v2/organizations/o1/chats/models/m1",
            host.toHttpUrl().spawnModel("o1", "m1").toString())
        assertEquals("$host/api/v2/organizations/o1/chats/models/gpt%204o",
            host.toHttpUrl().spawnModel("o1", "gpt 4o").toString())
        assertThrows(IllegalArgumentException::class.java) { host.toHttpUrl().spawnModel("a/b", "m1") }
        for (id in listOf("", ".", "..", "a/b", "a\\b", "a#b", "a?b")) {
            assertThrows(IllegalArgumentException::class.java) { host.toHttpUrl().spawnModel("o1", id) }
        }
    }

    @Test fun `decode trims the display name and falls back to the model name`() {
        assertEquals("GPT X", SpawnModel.decode(body(), "m1")?.label)
        assertEquals("gpt-x", SpawnModel.decode(body(displayName = null), "m1")?.label)
        assertEquals("gpt-x", SpawnModel.decode(body(displayName = "  "), "m1")?.label)
    }

    @Test fun `decode rejects a mismatched missing or numeric model id and malformed json`() {
        assertNull(SpawnModel.decode(body(), "other"))
        assertNull(SpawnModel.decode(body(id = null), "m1"))
        assertNull(SpawnModel.decode("""{"id":42}""", "42"))
        assertNull(SpawnModel.decode("{\"id\":\"m1\"", "m1"))
    }

    @Test fun `effort uses the requested value normalized then falls back to the default`() {
        val model = SpawnModel.decode(body(default = " low "), "m1")!!
        assertEquals("high", model.effort(" HIGH "))
        assertEquals("low", model.effort("ultra"))
        assertEquals("low", model.effort(null))
        assertEquals("minimal", model.effort("minimal"))
        assertNull(model.effort("none"))
    }

    @Test fun `effort needs a config and a known request or default`() {
        assertNull(SpawnModel.decode(body(), "m1")!!.effort("high"))
        assertNull(SpawnModel.decode(body(default = "ultra"), "m1")!!.effort("ultra"))
        assertNull(SpawnModel.decode(body(default = "ultra"), "m1")!!.effort(null))
        assertEquals("max", SpawnModel.decode(body(default = "ultra"), "m1")!!.effort("max"))
    }

    @Test fun `effort clamps to the max and an unknown max disables the label`() {
        val clamped = SpawnModel.decode(body(default = "low", max = "medium"), "m1")!!
        assertEquals("medium", clamped.effort("xhigh"))
        assertEquals("low", clamped.effort(null))
        assertEquals("low", clamped.effort("low"))
        assertNull(SpawnModel.decode(body(default = "low", max = "ultra"), "m1")!!.effort("high"))
    }

    @Test fun `the levels the server offers win over the configured bounds`() {
        fun model(levels: String, default: String?) = SpawnModel.decode(JSONObject(body(default = "low", max = "medium"))
            .put("reasoning_efforts", JSONArray(levels)).put("default_reasoning_effort", default).toString(), "m1")!!
        val sparse = model("""["low","medium","xhigh"]""", "medium")
        assertEquals("xhigh", sparse.effort("high"))
        assertEquals("medium", sparse.effort(null))
        assertEquals("xhigh", model("""["low","xhigh"]""", null).effort(null))
        assertNull(model("""["none","low"]""", "none").effort(null))
        assertNull(model("[]", null).effort("high"))
    }

    @Test fun `effort returns nothing when the effective value is none`() {
        assertNull(SpawnModel.decode(body(default = "none"), "m1")!!.effort(null))
        assertNull(SpawnModel.decode(body(default = "low", max = "none"), "m1")!!.effort("high"))
    }
}
