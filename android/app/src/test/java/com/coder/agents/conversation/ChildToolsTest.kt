package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ChildToolsTest {
    private fun call(id: String, name: String, args: Any? = JSONObject.NULL) = JSONObject()
        .put("type", "tool-call").put("tool_call_id", id).put("tool_name", name).put("args", args)
    private fun done(id: String, result: Any? = JSONObject.NULL) = JSONObject()
        .put("type", "tool-result").put("tool_call_id", id).put("result", result)
    private fun message(vararg parts: JSONObject) = ChatMessage(1, "assistant", JSONArray(parts).content())
    private fun childTools(vararg messages: ChatMessage) = ChildTools(messages.toList(), merged(messages))
    private fun merged(messages: Array<out ChatMessage>) =
        messages.fold(emptyMap<String, ToolResult>()) { all, one -> all + one.content.results }
    private fun tool(message: ChatMessage, name: String) =
        message.content.blocks.filterIsInstance<MessageBlock.Tool>().first { it.name == name }

    private fun ChildTools.waitFor(id: String) = describe(ChildAction.Wait, "wait_agent", JSONObject().put("chat_id", id), null)

    private fun failure(name: String, error: Any, body: JSONObject? = null, isError: Boolean? = null): Boolean {
        val part = done("t", body).put("tool_name", name).put("error", error).putOpt("is_error", isError)
        return message(part).content.results.getValue("t").failed
    }

    @Test fun `generic error metadata fails only when truthy`() {
        val running = JSONObject().put("status", "running")
        for (truthy in listOf(" ", "0", JSONObject().put("message", "boom"))) {
            assertTrue(failure("spawn_agent", truthy, running))
        }
        for (falsey in listOf(false, JSONObject.NULL, 0, 0.0, "")) {
            assertFalse(failure("spawn_agent", falsey, running))
        }
        assertTrue(failure("read_file", false, isError = true))
        assertFalse(failure("read_file", "boom", isError = false))
        assertTrue(failure("read_file", "boom", JSONObject().put("status", "completed")))
    }

    @Test fun `subagent completion rescues truthy metadata and padded status does not`() {
        assertFalse(failure("spawn_subagent", "boom", JSONObject().put("status", "COMPLETED")))
        assertFalse(failure("wait_agent", "boom", JSONObject().put("subagent_status", "Reported")))
        assertTrue(failure("spawn_agent", "boom", JSONObject().put("status", " completed ")))
        val nullish = JSONObject().put("status", JSONObject.NULL).put("subagent_status", "completed")
        assertFalse(failure("spawn_agent", "boom", nullish))
        assertTrue(failure("spawn_agent", "boom"))
    }

    @Test fun `variant precedence reads result then args then legacy keys then the tool name`() {
        fun variant(args: Any?, result: Any?): ChildVariant {
            val messages = arrayOf(message(call("s", "spawn_agent", args), done("s", result)))
            return childTools(*messages).describe(tool(messages[0], "spawn_agent"), merged(messages)["s"])!!.variant
        }
        assertEquals(ChildVariant.Explore, variant("{\"type\":\"computer_use\"}", "{\"type\":\"explore\"}"))
        assertEquals(ChildVariant.ComputerUse, variant("{\"type\":\"computer_use\"}", null))
        assertEquals(ChildVariant.Explore, variant(null, "{\"subagent_type\":\"explore\"}"))
        assertEquals(ChildVariant.ComputerUse, variant("{\"subagent_type\":\"computer_use\"}", null))
        assertEquals(ChildVariant.Explore, variant("{\"type\":\"explore\"}", "{\"subagent_type\":\"computer_use\"}"))
        assertEquals(ChildVariant.General, variant("{\"type\":\"weird\"}", null))
        assertEquals(ChildVariant.General, variant("  {\"type\":\"  GENERAL  \"}  ", null))
        for ((name, expected) in listOf("spawn_agent" to ChildVariant.General,
            "spawn_subagent" to ChildVariant.General, "spawn_explore_agent" to ChildVariant.Explore,
            "spawn_computer_use_agent" to ChildVariant.ComputerUse)) {
            val messages = arrayOf(message(call("s", name)))
            assertEquals(expected, childTools(*messages).describe(tool(messages[0], name), null)?.variant)
        }
        val overridden = arrayOf(message(call("s", "spawn_computer_use_agent", JSONObject("{\"type\":\"explore\"}"))))
        assertEquals(ChildVariant.Explore, childTools(*overridden).describe(tool(overridden[0], "spawn_computer_use_agent"), null)?.variant)
    }

    @Test fun `actions cover the catalog legacy names and reject unknown and acp tools`() {
        val entry = message(
            call("1", "spawn_agent"), call("2", "wait_agent"), call("3", "message_agent"),
            call("4", "interrupt_agent"), call("5", "close_agent"), call("6", "spawn_subagent"),
            call("7", "acp_spawn_agent"), call("9", "acp_wait_agent"), call("8", "deploy_agent"),
        )
        fun action(name: String): ChildAction? = childTools(entry).describe(tool(entry, name), null)?.action
        assertEquals(ChildAction.Spawn, action("spawn_agent"))
        assertEquals(ChildAction.Wait, action("wait_agent"))
        assertEquals(ChildAction.Message, action("message_agent"))
        assertEquals(ChildAction.Interrupt, action("interrupt_agent"))
        assertEquals(ChildAction.Interrupt, action("close_agent"))
        assertEquals(ChildAction.Spawn, action("spawn_subagent"))
        assertNull(action("acp_spawn_agent"))
        assertNull(action("acp_wait_agent"))
        assertNull(action("deploy_agent"))
        assertNull(childAction("acp_message_agent"))
        assertNull(childAction(""))
    }

    @Test fun `titles prefer the result over args and the latest provided title wins per child`() {
        val spawn = message(call("s", "spawn_agent", JSONObject().put("chat_id", "c1").put("title", "Builder")))
        val wait = message(call("w", "wait_agent"), done("w", JSONObject().put("chat_id", "c1").put("title", "  Renamed  ")))
        assertEquals("Renamed", childTools(spawn, wait).waitFor("c1").title)
        val argued = arrayOf(message(call("s", "spawn_agent", JSONObject().put("chat_id", "c2").put("title", "From args")),
            done("s", JSONObject().put("status", "completed"))))
        assertEquals("From args", childTools(*argued).describe(tool(argued[0], "spawn_agent"), merged(argued)["s"])!!.title)
        val both = arrayOf(message(call("s", "spawn_agent", JSONObject().put("chat_id", "c5").put("title", "Ignored")),
            done("s", JSONObject().put("title", "From result"))))
        assertEquals("From result", childTools(*both).describe(tool(both[0], "spawn_agent"), merged(both)["s"])!!.title)
        val plain = arrayOf(message(call("s", "spawn_agent", JSONObject().put("chat_id", "c3"))))
        assertNull(childTools(*plain).describe(tool(plain[0], "spawn_agent"), null)?.title)
        assertNull(childTools(*plain).waitFor("c3").title)
        val numeric = arrayOf(message(call("s", "spawn_agent", JSONObject().put("chat_id", "c4").put("title", 5))))
        assertNull(childTools(*numeric).describe(tool(numeric[0], "spawn_agent"), null)?.title)
    }

    @Test fun `malformed payloads degrade to the general fallback with strict string fields`() {
        val numeric = arrayOf(message(call("s", "spawn_agent", JSONObject().put("chat_id", 42).put("title", 5)),
            done("s", JSONObject().put("chat_id", "  c7  "))))
        val described = childTools(*numeric).describe(tool(numeric[0], "spawn_agent"), merged(numeric)["s"])!!
        assertEquals("c7", described.chatId)
        assertNull(described.title)
        assertEquals(ChildVariant.General, described.variant)
        val broken = arrayOf(message(call("b", "spawn_agent", "{oops"), done("b", "not json")))
        val brokenTool = childTools(*broken).describe(tool(broken[0], "spawn_agent"), merged(broken)["b"])!!
        assertEquals("", brokenTool.chatId)
        assertNull(brokenTool.title)
        assertEquals(ChildVariant.General, brokenTool.variant)
        val empty = ChildTools(emptyList(), emptyMap())
        assertEquals("", empty.describe(MessageBlock.Tool("x", "wait_agent", Payload("null", false), false), null)?.chatId)
        assertEquals("", empty.describe(MessageBlock.Tool("x", "wait_agent", null, false), null)?.chatId)
    }

    @Test fun `inferred variants follow the child but lose to the spawn tool name`() {
        val spawn = arrayOf(message(call("s", "spawn_agent", JSONObject().put("chat_id", "c1"))))
        val wait = arrayOf(message(call("w", "wait_agent"), done("w", JSONObject().put("chat_id", "c1"))))
        val explore = arrayOf(message(call("e", "spawn_explore_agent", JSONObject().put("chat_id", "c1"))))
        assertEquals(ChildVariant.General, childTools(*spawn).describe(tool(spawn[0], "spawn_agent"), null)?.variant)
        val waitTool = tool(wait[0], "wait_agent")
        assertEquals(ChildVariant.General, childTools(*spawn, *wait).describe(waitTool, merged(wait)["w"])?.variant)
        assertEquals(ChildVariant.Explore, childTools(*spawn, *wait, *explore)
            .describe(tool(explore[0], "spawn_explore_agent"), null)?.variant)
        assertEquals(ChildVariant.Explore, childTools(*spawn, *wait, *explore).describe(waitTool, merged(wait)["w"])?.variant)
        assertNull(childTools(*spawn, *wait).waitFor("c1").title)
    }

    @Test fun `model and effort fields appear only on spawns with trimmed and lowercased values`() {
        fun fields(action: String, args: JSONObject): Pair<String?, String?>? {
            val entry = arrayOf(message(call("s", action, args)))
            return childTools(*entry).describe(tool(entry[0], action), null)?.let { it.modelId to it.reasoningEffort }
        }
        val full = JSONObject().put("chat_id", "c").put("model_config_id", "  gpt  ").put("reasoning_effort", "  HIGH  ")
        assertEquals("gpt" to "high", fields("spawn_agent", full))
        assertEquals("gpt" to "high", fields("spawn_subagent", full))
        for (action in listOf("wait_agent", "message_agent", "interrupt_agent", "close_agent")) {
            assertNull(fields(action, full)?.first)
            assertNull(fields(action, full)?.second)
        }
        val strict = JSONObject().put("chat_id", "c").put("model_config_id", 7).put("reasoning_effort", "")
        assertNull(fields("spawn_agent", strict)?.first)
        assertNull(fields("spawn_agent", strict)?.second)
        assertEquals("gpt", fields("spawn_agent", JSONObject().put("chat_id", "c").put("model_config_id", "gpt\n"))?.first)
    }

    @Test fun `results resolve across messages and the result chat id wins`() {
        val spawn = message(call("s", "spawn_agent", JSONObject().put("chat_id", "args-id").put("title", "From args")))
        val finished = message(done("s", JSONObject().put("chat_id", "result-id").put("status", "completed")))
        val combined = childTools(spawn, finished)
        val described = combined.describe(tool(spawn, "spawn_agent"), merged(arrayOf(spawn, finished))["s"])!!
        assertEquals("result-id", described.chatId)
        assertEquals("From args", described.title)
        assertEquals(ChildVariant.General, described.variant)
        assertEquals("From args", combined.waitFor("result-id").title)
        assertEquals(ChildVariant.General, combined.waitFor("result-id").variant)
        assertNull(combined.waitFor("args-id").title)
    }

    @Test fun `links take only plain or recoverable path segments and discard foreign queries`() {
        val children = ChildTools(emptyList(), emptyMap())
        fun target(id: String) = children.waitFor(id).target
        assertEquals("agent-1_A.~", target("  agent-1_A.~ "))
        assertEquals("one", target("one?x=2"))
        assertEquals("two", target("two extra"))
        for (id in listOf("", "?id", "/path", "bad/id", "bad#path", "https://example.com", "%2e", ".", "..?x")) {
            assertNull(id, target(id))
        }
    }

    @Test fun `live results enrich durable spawns but cannot replace final data or change a calls origin`() {
        val spawn = message(call("s", "spawn_explore_agent", JSONObject().put("title", "Reader")))
        val live = MessageContent().append(done("s", JSONObject().put("chat_id", "c")), true)
            .append(call("w", "wait_agent", JSONObject().put("chat_id", "c")), true)
        val tools = Transcript(listOf(spawn), ChatStatus.Running).Tools(live.results)
        val wait = live.blocks.single() as MessageBlock.Tool
        val target = tools.children.describe(wait, null)!!
        assertTrue(wait.live)
        assertTrue(tools.running(wait))
        assertFalse(tool(spawn, "spawn_explore_agent").live)
        assertFalse(tools.running(tool(spawn, "spawn_explore_agent")))
        assertEquals("Reader", target.title)
        assertEquals(ChildVariant.Explore, target.variant)
        val final = message(done("s", JSONObject().put("chat_id", "other")))
        val durable = Transcript(listOf(spawn, final)).Tools(live.results)
        assertNull(durable.children.describe(wait, null)?.title)
        assertEquals("Reader", durable.children.waitFor("other").title)
    }

    @Test fun `status override and timeout respect failed and completed calls`() {
        fun status(raw: Any, running: Boolean = true, failed: Boolean = false, override: String? = null): ChildStatus {
            val result = message(done("s", raw).put("is_error", failed)).content.results.getValue("s")
            return childStatus(result, result.value.fields(), running, override?.let(ChatStatus::of))
        }
        val pending = JSONObject().put("subagent_status", "running")
        for (value in listOf("pending", "running", "awaiting", "future")) {
            assertTrue(status(pending, override = value).running)
            assertFalse(status(pending, false, override = value).running)
        }
        for (value in listOf("waiting", "paused", "terminated", "completed", "reported")) {
            assertFalse(status(pending, override = value).running)
        }
        val completed = JSONObject().put("status", " Reported ")
        assertTrue(status(completed).success)
        assertTrue(status(completed, override = "error").failed)
        assertTrue(status(pending, failed = true, override = "completed").failed)
        assertTrue(status(JSONObject().put("timed_out", true), false).timeout)
        assertTrue(status("Timed OUT waiting", failed = true).timeout)
        assertTrue(status(JSONObject().put("error", "timed out"), failed = true).timeout)
        assertFalse(status("Timed out").timeout)
        assertFalse(status(JSONObject().put("timed_out", "true"), false).timeout)
        assertFalse(status(JSONObject().put("report", "Timed out"), failed = true).timeout)
    }

    @Test fun `changing unrelated live results reuse the durable children lookup`() {
        val spawn = message(call("s", "spawn_explore_agent", JSONObject().put("title", "Reader")))
        val final = message(done("s", JSONObject().put("chat_id", "c1")))
        val transcript = Transcript(listOf(spawn, final))
        val durable = transcript.tools(emptyMap())
        val shadow = MessageContent().append(done("s", JSONObject().put("chat_id", "c2").put("title", "Live")), true)
        val plain = MessageContent().append(done("x", JSONObject().put("output", "log")), true)
        val more = MessageContent().append(done("y", JSONObject().put("output", "more")), true)
        assertSame(durable.children, transcript.tools(shadow.results).children)
        assertSame(durable.children, transcript.tools(plain.results).children)
        assertSame(durable.children, transcript.tools(more.results).children)
        val shadowed = transcript.tools(shadow.results)
        assertEquals("Reader", shadowed.children.waitFor("c1").title)
        assertNull(shadowed.children.waitFor("c2").title)
    }

    @Test fun `an unresolved live child updates the inferred title and variant and resets to durable`() {
        val spawn = message(call("s", "spawn_agent", JSONObject().put("chat_id", "c1")))
        val transcript = Transcript(listOf(spawn), ChatStatus.Running)
        val durable = transcript.tools(emptyMap())
        assertNull(durable.children.waitFor("c1").title)
        assertEquals(ChildVariant.General, durable.children.waitFor("c1").variant)
        val live = MessageContent().append(done("s",
            JSONObject().put("chat_id", "c1").put("title", "Live name").put("type", "explore")), true)
        val tools = transcript.tools(live.results)
        assertNotSame(durable.children, tools.children)
        assertEquals("Live name", tools.children.waitFor("c1").title)
        assertEquals(ChildVariant.Explore, tools.children.waitFor("c1").variant)
        assertSame(durable.children, transcript.tools(MessageContent().results).children)
    }
}
