package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ContextUsageTest {
    private val chat = ChatModel("chat", "Chat", "p", "P", emptyList(), null, contextLimit = 100000, compressionThreshold = 90.0)
    private val catalog = ModelCatalog(listOf(chat, chat.copy(id = "override", contextLimit = 75000)), null, false)
    private val initial = ConversationState.seed("c", JSONObject("""{"snapshot_version":4,"messages":[
        {"id":1,"role":"assistant","usage":{"input_tokens":30000,"output_tokens":2000,"reasoning_tokens":1555,
        "cache_read_tokens":2000,"cache_creation_tokens":4000,"context_limit":100000}},{"id":2,"role":"user"}]}"""))

    @Test fun `shared context usage contract`() {
        val data = requireNotNull(javaClass.getResourceAsStream("/contracts/context-usage.json"))
        val examples = JSONArray(data.bufferedReader().use { it.readText() })
        assertTrue(examples.length() > 0)
        for (index in 0 until examples.length()) {
            val example = examples.getJSONObject(index)
            val name = example.getString("name")
            val expected = example.getJSONObject("expected")
            val activeLimit = if (example.has("activeLimit")) example.getLong("activeLimit") else null
            val usage = ConversationState.seed("c", example).messages.latestUsage(activeLimit)
            assertEquals(name, if (expected.isNull("used")) null else expected.getLong("used"), usage.used)
            assertEquals(name, if (expected.isNull("limit")) null else expected.getLong("limit"), usage.limit)
            assertEquals(name, expected.getBoolean("estimated"), usage.estimated)
        }
    }

    @Test fun `measured usage includes cache writes and reads but does not double count reasoning`() {
        assertEquals(TokenUsage(38000, 100000), initial.messages.latestUsage(90000))
        val partial = initial.frame("""[{"type":"message","message":{"id":4,"role":"assistant","usage":{"reasoning_tokens":5}}}]""")
        assertEquals(TokenUsage(reported = true), partial.messages.latestUsage(90000))
        val reset = partial.frame("""[{"type":"history_reset","snapshot_version":5,"history_reset":{"from_message_id":3}}]""")
        assertEquals(TokenUsage(38000, 100000), reset.messages.latestUsage(null))
    }

    @Test fun `boundaries win over usage and only a successful summary may estimate`() {
        fun usage(part: String, model: Long? = null) = initial.frame("""[{"type":"message","message":{"id":4,"role":"tool",
            "usage":{"input_tokens":42},"content":[$part]}}]""").messages.latestUsage(model)
        val part = """{"type":"tool-result","tool_call_id":"id","tool_name":"chat_summarized","is_error":false,
            "result":{"estimated_context_tokens":400,"context_limit_tokens":500}}"""
        assertEquals(TokenUsage(400, 500, true), usage(part))
        assertEquals(TokenUsage(400, 800, true), usage(part, 800))
        assertEquals(TokenUsage(), usage(part.replace("400", "0")))
        assertEquals(TokenUsage(), usage(part.replace("400", "1.25")))
        assertEquals(TokenUsage(), usage(part.replace("false", "true")))
        assertEquals(TokenUsage(), usage(part.replace("tool-result", "tool-call")))
        assertEquals(TokenUsage(), usage(part.replace("chat_summarized", "chat_cleared")))
    }

    @Test fun `smaller absolute trigger wins with ties to chat and no tick beyond the displayed window`() {
        val personal = JSONObject("""{"thresholds":[{"model_config_id":"chat","threshold_percent":80}]}""")
        val override = JSONObject("""{"overrides":[{"context":"compaction","model_config_id":"override"}]}""")
        val settings = ContextSettings.decode(personal, override)
        assertEquals(Compaction(60.0, organization = true), settings.resolve(catalog, "chat", 100000))
        assertEquals(Compaction(100.0, organization = true), settings.resolve(catalog, "chat", 60000))
        assertNull(settings.resolve(catalog, "chat", 59999))
        assertEquals(Compaction(60.0), settings.copy(personal = mapOf("chat" to 60.0)).resolve(catalog, "chat", 100000))
        assertEquals(Compaction(80.0, unavailable = true), ContextSettings.decode(personal, null).resolve(catalog, "chat", 100000))
        assertEquals(Compaction(90.0), ContextSettings.decode(null, JSONObject()).resolve(catalog, "chat", 100000))
        assertNull(settings.resolve(catalog, "missing", 100000))
    }

    @Test fun `the sheet offers the saved threshold and says when the override applies`() {
        val settings = ContextSettings(emptyMap(), "override", false)
        val default = settings.setting(catalog, "chat", 100000)!!
        assertEquals(90 to false, default.percent to default.saved)
        assertEquals(60.0, default.organizationPercent!!, 0.0)
        assertEquals(listOf(false, true, true), listOf(60, 65, 100).map(default::organizationApplies))
        assertFalse(settings.setting(catalog, "chat", 59999)!!.organizationApplies(100))
        assertEquals(60.0, settings.setting(catalog, "chat", null)!!.organizationPercent!!, 0.0)
        val saved = settings.withPersonal("chat", 100).copy(overrideModel = null).setting(catalog, "chat", null)!!
        assertEquals(100 to true, saved.percent to saved.saved)
        assertFalse(saved.organizationApplies(100))
        assertFalse(settings.withPersonal("chat", 40).withPersonal("chat", null).setting(catalog, "chat", null)!!.saved)
        assertNull(ContextSettings.decode(null, JSONObject()).setting(catalog, "chat", 100000))
    }

    @Test fun `resource errors stay visible and refresh has no JSON payload`() {
        val context = PinnedContext.decode(JSONObject("""{"dirty":true,"resources":[{"kind":"skill","source":"/a/build","status":"ok"},
            {"kind":"instruction_file","source":"/b","status":"unreadable","error":"Denied"},
            {"kind":"mcp_server","source":"server","status":"ok","tools":[{"name":"Read"}]}]}"""))
        assertTrue(context.dirty)
        assertEquals(listOf("build", "/b", "server"), context.resources.map { it.name })
        assertEquals("Denied", context.resources[1].error)
        assertEquals("Read", context.resources.last().tools.single().first)
        val host = "https://coder.example.com/".toHttpUrl()
        assertEquals("/api/v2/chats/config/user-compaction-thresholds", host.compactionThresholds.encodedPath)
        assertEquals("/api/v2/organizations/o/chats/model-overrides", host.contextOverrides("o").encodedPath)
        val refresh = ConversationRequests(host, "c").refreshContext()
        assertEquals("PUT", refresh.method)
        assertEquals("/api/v2/chats/c/context", refresh.url.encodedPath)
        assertEquals(0L, refresh.body!!.contentLength())
    }

    @Test fun `resource names directories and harness metadata follow the pinned fallbacks`() {
        val context = PinnedContext.decode(JSONObject("""{"resources":[
            {"kind":"instruction_file","source":"/a/AGENTS.md","status":"ok"},
            {"kind":"instruction_file","source":"/b/AGENTS.md","status":"ok"},
            {"kind":"instruction_file","source":"/AGENTS.md","status":"ok"},
            {"kind":"instruction_file","source":"AGENTS.md","status":"ok"},
            {"kind":"skill","source":"skills/deploy/","status":"ok"},
            {"kind":"skill","source":"/a/build","skill_name":"Build","skill_description":"Builds the app","status":"ok"},
            {"kind":"skill","source":"/a/broken","status":"invalid","error":"Unknown skill"},
            {"kind":"acp_harness","source":"gemini","source_path":"/cfg","status":"ok"},
            {"kind":"acp_harness","source":"codex","status":"ok"},
            {"kind":"mcp_config","source":"/home/.mcp.json","status":"ok"},
            {"kind":"mcp_server","source":"srv/deploy","status":"ok","tools":[{"name":"Read"}]},
            {"kind":"mcp_server","source":"down","status":"mystery","error":"Refused"}
        ]}"""))
        val rows = context.resources
        assertEquals(listOf("/a/AGENTS.md", "/b/AGENTS.md", "/AGENTS.md", "AGENTS.md", "skills/deploy/",
            "Build", "broken", "gemini", "codex", "/home/.mcp.json", "srv/deploy", "down"),
            rows.map { it.name })
        assertEquals(listOf("/a", "/b", "/", "", "skills/deploy", "/a", "/a", "/cfg", "", "", "", ""),
            rows.map { it.directory })
        assertEquals(listOf("Builds the app"), rows.mapNotNull { it.description })
        assertEquals(listOf(".mcp.json", "deploy", "down"), rows.takeLast(3).map { it.issueName })
        assertEquals("mystery", rows.last().status)
        assertEquals(listOf("Unknown skill", "Refused"), rows.mapNotNull { it.error })
    }
}
