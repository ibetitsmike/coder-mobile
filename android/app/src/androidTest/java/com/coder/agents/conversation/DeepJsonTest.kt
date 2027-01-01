package com.coder.agents.conversation

import com.coder.agents.wire.parseableJson
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/** Only Android's own JSON parser has no limit for nested text, so these cases need a device. */
class DeepJsonTest {
    private val lists = "[".repeat(100_000)
    private val objects = "{\"a\":".repeat(100_000)
    private val chatId = "5b1f0c0e-6f0d-4d1c-9a57-0c2f5a3d7e10"

    @Test fun textOfAToolStaysText() = runBlocking(Dispatchers.Default) {
        assertNull(Payload(objects, false).fields())
        assertNull(Payload(objects, true).fields())
        val bash = MessageBlock.Tool("b", "bash", Payload("""{"command":"x","description":"x"}""", false), false)
        assertEquals(lists, bash.shell(ToolResult(Payload(lists, false), false, false, ""), false, emptyMap())!!.output)
    }

    @Test fun aResponseParsesUpToTheLimit() = runBlocking(Dispatchers.Default) {
        fun body(levels: Int) = "{\"a\":" + "[".repeat(levels - 1) + "]".repeat(levels - 1) + "}"
        assertEquals(body(200), JSONObject(body(200).parseableJson()).toString())
        assertThrows(JSONException::class.java) { JSONObject(body(10_000).parseableJson()) }
        Unit
    }

    @Test fun textOfAnInnerCallStaysText() = runBlocking(Dispatchers.Default) {
        val call = JSONObject("""{"key":{"chat_id":"$chatId","assistant_message_id":2,"provider_call_id":"b",
            "request_id":"00000000-0000-4000-8000-000000000001"},"tool_id":"builtin:web_fetch","state":"completed","seq":1,"input":{}}""")
            .put("result", JSONObject().put("status", "completed")
                .put("content", JSONArray().put(JSONObject().put("type", "text").put("text", lists))))
        val read = ConversationRequests("https://coder.example.com".toHttpUrl(), chatId)
            .readInnerCalls(2) { JSONObject().put("calls", JSONArray().put(call)).toString() }
        assertEquals(lists, read.single().value.fields()!!.getString("output"))
    }
}
