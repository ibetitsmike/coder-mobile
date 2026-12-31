package com.coder.agents.conversation

import com.coder.agents.wire.optional
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ComposerCatalogTest {
    private val data = """{"providers":[
      {"id":"a","type":"vendor-a","display_name":"Zeta","available":true},
      {"id":"b","type":"vendor-b","display_name":"Alpha","available":true},
      {"id":"c","type":"c","available":true,"enabled":false},
      {"id":"d","type":"d","available":false,"unavailable_reason":"user_api_key_required"},
      {"id":"e","type":"","available":true}],"models":[]}"""

    private fun catalog(): ModelCatalog {
        val json = JSONObject(data)
        fun add(id: String, provider: String, org: String = "org", name: String = id) {
            json.getJSONArray("models").put(JSONObject("""{"id":"$id","organization_id":"$org","enabled":${id != "off"},
                "is_default":${id == "preferred"},"ai_provider_id":"$provider","model":"$name","display_name":" ",
                "compression_threshold":${if (id == "preferred") 82 else null},
                "model_config":{"reasoning_effort":{"default":"medium"}},"reasoning_efforts":["medium","future"]}"""))
        }
        add("other", "a", "elsewhere")
        add("off", "a")
        add("preferred", "a")
        add("two", "b")
        add("one", "b")
        add("blank", "b", name = " ")
        for (key in listOf("c", "d", "e", "missing")) add(key, key)
        return ModelCatalog.decode(json.toString(), "org")
    }

    @Test fun `only available organization models appear ordered by provider then name`() {
        val models = catalog()
        assertEquals(listOf("one", "two", "preferred"), models.options.map { it.label })
        assertTrue(models.needsKey)
        assertEquals("one", models.selected(" one ", "two")?.id)
        assertEquals("two", models.selected("gone", "two")?.id)
        assertEquals("preferred", models.selected(null, "other")?.id)
        assertTrue(models.unavailable("other"))
        assertFalse(models.unavailable("00000000-0000-0000-0000-000000000000"))
        assertFalse(models.unavailable(" "))
        assertEquals("one", models.copy(defaultId = "off").selected(null, null)?.id)
        assertNull(ModelCatalog.decode(data, "org").selected(null, null))
        assertThrows(JSONException::class.java) { ModelCatalog.decode("{}", "org") }
    }

    @Test fun `decoding preserves numeric and null model compression thresholds`() {
        val models = catalog()
        assertEquals(82.0, models.model("preferred")?.compressionThreshold)
        assertNull(models.model("one")?.compressionThreshold)
    }

    @Test fun `model search includes provider type internal model name and compact context window`() {
        val model = catalog().options.first().copy(name = "raw-name", contextLimit = 128000L)
        assertTrue(model.matches(" ALPHA "))
        assertTrue(model.matches("vendor-b"))
        assertTrue(model.matches("raw-name"))
        assertTrue(model.matches("128k"))
        assertFalse(model.matches("126k"))
        assertTrue(model.copy(contextLimit = 1_000_000).matches("1M"))
        assertTrue(model.copy(contextLimit = 1_500_000).matches("1.5m"))
    }

    @Test fun `effort accepts new values but never sends one the selected model does not list`() {
        val model = catalog().options.first()
        assertEquals("future", model.effort("future"))
        assertEquals("future", model.copy(defaultEffort = null).effort(null))
        assertNull(model.copy(efforts = emptyList()).effort("future"))
    }

    @Test fun `a level the model does not offer resolves like on the server`() {
        val cases = JSONObject(javaClass.getResourceAsStream("/contracts/effort-fallback.json")!!.reader().readText()).getJSONArray("cases").objects()
        assertTrue(cases.isNotEmpty())
        for (case in cases) assertEquals(case.getString("name"), case.optional("effort"),
            resolveEffort(case.optional("requested"), case.getJSONArray("efforts").strings(), case.optional("default")))
    }

    @Test fun `the explicit effort default takes precedence when the model advertises it`() {
        val json = JSONObject(data)
        json.getJSONArray("models").put(JSONObject("""{"id":"m","organization_id":"org","enabled":true,
            "ai_provider_id":"a","model":"model","default_reasoning_effort":"none","reasoning_efforts":["none","high"],
            "model_config":{"reasoning_effort":{"default":"high"}}}"""))
        assertEquals("none", ModelCatalog.decode(json.toString(), "org").model("m")?.effort(null))
    }

    @Test fun `only enabled default and forced MCP servers start selected`() {
        val servers = """[{"id":"a","enabled":true,"availability":"force_on"},
            {"id":"b","enabled":false,"availability":"default_on"},
            {"id":"c","enabled":true,"availability":"default_off"},
            {"id":"d","enabled":true,"availability":"default_on"}]"""
        assertEquals(listOf("a", "d"), McpServers.decode(servers, null).defaults)
        assertEquals(McpServers(loaded = true), McpServers.decode("[]", null))
    }

    @Test fun `MCP servers keep their icon and own the tools named after their slug`() {
        val servers = McpServers.decode("""[{"id":"a","enabled":true,"slug":"super","icon_url":"/icon/super.svg"},
            {"id":"b","enabled":true,"slug":"super__link","icon_url":""},{"id":"c","enabled":true,"slug":""},{"id":"d","enabled":true}]""", null).enabled
        assertEquals(listOf("/icon/super.svg", "", null, null), servers.map { it.iconUrl })
        assertEquals("a", servers.owning("super__chat_start")?.id)
        assertEquals("b", servers.owning("super__link__open")?.id)
        assertNull(servers.owning("superblink__chat_start"))
        assertNull(servers.owning("execute"))
        fun call(name: String, server: String?) = MessageBlock.Tool("t", name, null, false, mcpServerConfigId = server)
        assertEquals("b", servers.running(call("chat_wait", "b"), null)?.id)
        assertNull(servers.running(call("chat_wait", null), null))
        assertNull(servers.running(call("chat_wait", "gone"), null))
        assertNull(servers.running(call("open_preview", "b"), null))
    }

    @Test fun `saved MCP choices are filtered in order before merging forced ids and disconnected switches are locked`() {
        val body = """[{"id":"a","enabled":true,"availability":"force_on"},
            {"id":"b","enabled":false,"availability":"default_on"},
            {"id":"c","enabled":true,"availability":"default_off","auth_type":"oauth2"},
            {"id":"d","enabled":true,"availability":"default_on"},
            {"id":"e","enabled":true,"auth_type":"oauth2","auth_connected":true,"display_name":"Online"}]"""
        val servers = McpServers.decode(body, """["e",null,2,"b","unknown","c"]""")
        assertEquals(listOf("e", "c", "a"), servers.defaults)
        assertEquals("Online", servers.enabled.last().name)
        assertEquals(listOf("a"), McpServers.decode(body, "[]").defaults)
        assertEquals(listOf("a", "d"), McpServers.decode(body, "{").defaults)
        for (id in listOf("a", "b", "c", "absent")) assertNull(servers.toggle(id, servers.defaults))
        assertEquals(listOf("c", "a"), servers.toggle("e", servers.defaults))
        assertEquals(listOf("d"), servers.toggle("d", emptyList()))
    }
}
