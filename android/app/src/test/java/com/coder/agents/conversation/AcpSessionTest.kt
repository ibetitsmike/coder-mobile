package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AcpSessionTest {
    private fun session(directory: String = "/work", harness: String = "native") = JSONObject()
        .put("working_directory", directory).put("harness_id", harness).put("session_id", "id/? x=1 &雪")
    private fun call(id: String, args: JSONObject, action: AcpAction = AcpAction.Spawn) =
        MessageBlock.Tool(id, action.tool, Payload(args.toString(), true), false)
    private fun result(payload: JSONObject) = ToolResult(Payload(payload.toString(), false), false, false, "")
    private val empty = MessageContent()
    private val spawn = call("s", JSONObject("""{"prompt":"Investigate","working_directory":"/work","agent":{"harness_id":"native"}}"""))
    private val label = result(JSONObject().put("session_id", "id/? x=1 &雪").put("harness_display_name", "Tester"))

    @Test fun `session identity includes the harness and directory and never uses a partial key`() {
        val calls = listOf(spawn, call("t", session("/tmp").put("prompt", "Other directory")),
            call("c", session(harness = "other").put("prompt", "Other harness")),
            call("m", session().put("message", "Follow up"), AcpAction.Message))
        val transcript = Transcript(listOf(ChatMessage(1, "assistant", MessageContent(calls)),
            ChatMessage(2, "tool", MessageContent(results = mapOf("s" to label)))))
        val sessions = transcript.acpSessions
        assertEquals(AcpSession("Tester", "Investigate"), sessions.resolve(session(), null, empty))
        assertEquals(AcpSession("native", "Other directory"), sessions.resolve(session(), session("/tmp"), empty))
        assertEquals(AcpSession("other", "Other harness"), sessions.resolve(session(harness = "other"), null, empty))
        assertEquals(AcpSession("native", ""), sessions.resolve(session().put("working_directory", ""), null, empty))
        assertEquals(AcpSession("Direct", "Investigate"), sessions.resolve(session(),
            JSONObject().put("harness_display_name", "Direct"), empty))
    }

    @Test fun `unloaded spawn recovers the display name only from a later lifecycle result`() {
        val follow = call("m", session().put("message", "Follow up"), AcpAction.Message)
        val result = result(session().put("harness_display_name", "Worker"))
        val sessions = AcpSessions(listOf(ChatMessage(1, "assistant", MessageContent(listOf(follow)))), mapOf("m" to result))
        assertEquals(AcpSession("Worker", ""), sessions.resolve(session(), null, empty))
        assertNull(AcpAction.from("acp_future_tool"))
    }

    @Test fun `live tools or results can supply the session without modifying durable history`() {
        val pending = AcpSessions(listOf(ChatMessage(1, "assistant", MessageContent(listOf(spawn)))), emptyMap())
        val results = MessageContent(results = mapOf("s" to label))
        val expected = AcpSession("Tester", "Investigate")
        assertEquals(expected, pending.resolve(session(), null, results))
        assertEquals(expected, AcpSessions(emptyList(), emptyMap()).resolve(session(), null, results.copy(blocks = listOf(spawn))))
        assertEquals(AcpSession("native", ""), pending.resolve(session(), null, empty))
    }

    @Test fun `ACP errors accept plain text and API envelopes without serialized details`() {
        val envelope = JSONObject().put("message", "Sign in again").put("detail", "expired").put("validations", JSONArray())
        assertEquals("Sign in again", acpFailure(null, JSONObject().put("error", envelope)))
        assertEquals("Sign in again", acpFailure(null, JSONObject().put("error", envelope.toString())))
        assertEquals("Sign in again", acpFailure(result(envelope).copy(failed = true), envelope))
        assertEquals("[network] Offline", acpFailure(null, JSONObject().put("error", "[network] Offline")))
        val failed = ToolResult(Payload("Not permitted", true), true, false, "")
        assertEquals("Not permitted", acpFailure(failed, null))
        assertNull(acpFailure(failed.copy(failed = false), null))
    }

    @Test fun `failed calls without usable text cannot fall through to raw input and output`() {
        val failed = result(JSONObject().put("messages", "hidden")).copy(failed = true)
        assertEquals("", acpFailure(failed, null))
        assertEquals("", acpFailure(failed.copy(value = null), null))
        assertEquals("", acpFailure(null, JSONObject().put("error", JSONObject().put("message", 7))))
        val invalid = JSONObject().put("message", "Offline").put("detail", 5)
        assertEquals("", acpFailure(null, JSONObject().put("error", invalid)))
        val badValidations = JSONObject().put("message", "Offline").put("validations", 5)
        assertEquals("", acpFailure(null, JSONObject().put("error", badValidations)))
    }

    @Test fun `false and null and all numeric zero representations fall through to the failed result`() {
        val message = JSONObject().put("message", "Offline")
        for (value in listOf(false, JSONObject.NULL, 0, 0L, 0.0, -0.0)) {
            val output = JSONObject().put("error", value)
            assertNull(acpFailure(null, output))
            assertNull(acpFailure(result(message).copy(failed = false), output))
            assertEquals("Offline", acpFailure(result(message).copy(failed = true), output))
        }
        assertNull(acpFailure(null, JSONObject("""{"error":0}""")))
        assertNull(acpFailure(null, JSONObject("""{"error":0.0}""")))
        assertEquals("0", acpFailure(null, JSONObject().put("error", "0")))
        assertEquals("", acpFailure(null, JSONObject().put("error", 0.1)))
    }

    @Test fun `ordinary calls keep the fallback at the depth limit`() {
        assertNull(acpFailure(null, null))
        assertNull(acpFailure(null, JSONObject().put("error", "")))
        val output = JSONObject().put("message", "Ready")
        assertNull(acpFailure(result(output), output))
    }
}
