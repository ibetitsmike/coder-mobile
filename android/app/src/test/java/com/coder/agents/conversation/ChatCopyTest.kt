package com.coder.agents.conversation

import java.math.BigDecimal
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatCopyTest {
    private val contract = JSONObject(javaClass.getResourceAsStream("/contracts/saved-chat.json")!!.reader().readText())
    private val chat = JSONObject().put("id", CHAT_ID)

    @Test fun `updates and reopen repair match the saved contract and conversation state`() {
        val updates = contract.getJSONArray("updates")
        for (index in 0 until updates.length()) {
            val case = updates.getJSONObject(index)
            val page = case.getJSONObject("page")
            var state = ConversationState.seed(CHAT_ID, page)
            for (frameIndex in 0 until case.getJSONArray("frames").length()) {
                state = state.frame(case.getJSONArray("frames").getJSONArray(frameIndex).toString())
            }
            val saved = state.encodeCopy(chat, Int.MAX_VALUE)
            assertJson(case.getJSONObject("saved").put("chat", chat), saved)
            assertState(state, saved!!)
            if (case.has("after_reopen")) {
                val reopen = case.getJSONArray("after_reopen")
                for (frameIndex in 0 until reopen.length()) {
                    state = state.frame(reopen.getJSONArray(frameIndex).toString())
                }
                val repaired = state.encodeCopy(chat, Int.MAX_VALUE)
                assertJson(case.getJSONObject("saved_after_reopen").put("chat", chat), repaired)
                assertState(state, repaired!!)
            }
        }
    }

    @Test fun `trims match the message byte contract`() {
        val trims = contract.getJSONArray("trims")
        for (index in 0 until trims.length()) {
            val case = trims.getJSONObject(index)
            val state = ConversationState.seed(CHAT_ID, case.getJSONObject("page"))
            val saved = state.encodeCopy(chat, case.getInt("chat_bytes"))
            if (case.isNull("saved")) assertNull(saved)
            else assertJson(case.getJSONObject("saved").put("chat", chat), saved)
        }
    }

    @Test fun `an older page is added and a reset rejects its stale request`() {
        val page = contract.getJSONArray("updates").getJSONObject(0).getJSONObject("page")
        val older = olderPage()
        var state = ConversationState.seed(CHAT_ID, page)
        state = state.older(older, state.resetVersion)
        var saved = state.encodeCopy(chat, Int.MAX_VALUE)!!
        assertEquals(listOf(103L, 102L, 101L, 100L, 99L), saved.ids())
        assertEquals(90L, saved.getLong("turn_start_id"))
        assertTrue(saved.getBoolean("has_more"))

        var reset = ConversationState.seed(CHAT_ID, page)
        val requestedAtReset = reset.resetVersion
        reset = reset.frame("""[{"type":"history_reset","chat_id":"$CHAT_ID","snapshot_version":2,
            "history_reset":{"from_message_id":102}}]""")
        saved = reset.older(older, requestedAtReset).encodeCopy(chat, Int.MAX_VALUE)!!
        assertFalse(saved.ids().contains(99L))
        assertEquals(100L, saved.getLong("turn_start_id"))

        saved = reset.older(older, reset.resetVersion).encodeCopy(chat, Int.MAX_VALUE)!!
        assertTrue(saved.ids().contains(99L))
        assertEquals(90L, saved.getLong("turn_start_id"))
    }

    @Test fun `another chat event and its version are ignored`() {
        val page = contract.getJSONArray("updates").getJSONObject(0).getJSONObject("page")
        var state = ConversationState.seed(CHAT_ID, page)
        val before = state.encodeCopy(chat, Int.MAX_VALUE)!!
        state = state.frame("""[{"type":"message","chat_id":"another-chat","snapshot_version":99,
            "message":{"id":999,"role":"user","content":[]}}]""")
        assertJson(before, state.encodeCopy(chat, Int.MAX_VALUE))
    }

    @Test fun `the raw chat answer and unknown message fields are saved`() {
        val page = contract.getJSONArray("updates").getJSONObject(0).getJSONObject("page")
        val rawChat = JSONObject().put("id", CHAT_ID).put("title", "Raw title")
            .put("server_field", JSONObject().put("value", 1))
        val message = JSONObject().put("id", 104).put("chat_id", CHAT_ID).put("role", "assistant")
            .put("content", JSONArray().put(JSONObject().put("type", "file").put("data", "aGVsbG8=")))
            .put("server_field", "keep me")
        var state = ConversationState.seed(CHAT_ID, page)
        state = state.frame(JSONArray().put(JSONObject().put("type", "message").put("chat_id", CHAT_ID)
            .put("snapshot_version", 2).put("message", message)).toString())
        val saved = state.encodeCopy(rawChat, Int.MAX_VALUE)!!
        assertJson(rawChat, saved.getJSONObject("chat"))
        assertJson(message, saved.getJSONArray("messages").getJSONObject(0))
    }

    @Test fun `an unchanged message keeps the same history list`() {
        val page = contract.getJSONArray("updates").getJSONObject(0).getJSONObject("page")
        val state = ConversationState.seed(CHAT_ID, page)
        val row = page.getJSONArray("messages").getJSONObject(0)
        val frame = JSONArray().put(JSONObject().put("type", "message").put("chat_id", CHAT_ID)
            .put("message", row)).toString()
        assertSame(state.messages, state.frame(frame).messages)
    }

    private fun assertState(expected: ConversationState, page: JSONObject) {
        val actual = ConversationState.seed(CHAT_ID, page)
        assertEquals(expected.messages, actual.messages)
        assertEquals(expected.queue, actual.queue)
        assertEquals(expected.hasMore, actual.hasMore)
        assertEquals(expected.version, actual.version)
        assertEquals(expected.turnStartId, actual.turnStartId)
    }

    private fun olderPage(): JSONObject = JSONObject()
        .put("messages", JSONArray().put(JSONObject().put("id", 99).put("chat_id", CHAT_ID)
            .put("role", "user").put("content", JSONArray().put(JSONObject().put("type", "text").put("text", "Older")))))
        .put("queued_messages", JSONArray())
        .put("has_more", true)
        .put("turn_start_id", 90)
        .put("snapshot_version", 1)

    private fun JSONObject.ids(): List<Long> {
        val rows = getJSONArray("messages")
        return List(rows.length()) { rows.getJSONObject(it).getLong("id") }
    }

    private fun assertJson(expected: Any?, actual: Any?) {
        when (expected) {
            is JSONObject -> {
                assertTrue(actual is JSONObject)
                val right = actual as JSONObject
                assertEquals(expected.length(), right.length())
                val keys = expected.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    assertJson(expected.get(key), right.get(key))
                }
            }
            is JSONArray -> {
                assertTrue(actual is JSONArray)
                val right = actual as JSONArray
                assertEquals(expected.length(), right.length())
                for (index in 0 until expected.length()) assertJson(expected.get(index), right.get(index))
            }
            is Number -> {
                assertTrue(actual is Number)
                assertEquals(0, BigDecimal(expected.toString()).compareTo(BigDecimal((actual as Number).toString())))
            }
            else -> assertEquals(expected, actual)
        }
    }

    companion object {
        private const val CHAT_ID = "20000000-0000-4000-8000-000000000244"
    }
}
