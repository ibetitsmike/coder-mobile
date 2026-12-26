package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FileEvictionTest {
    private fun file(id: String?, data: String? = null): JSONObject {
        val part = JSONObject().put("type", "file")
        if (!id.isNullOrEmpty()) part.put("file_id", id)
        if (data != null) part.put("data", data)
        return part
    }

    private fun result(recording: String?, thumbnail: String? = null): JSONObject {
        val body = JSONObject()
        if (recording != null) body.put("recording_file_id", recording)
        if (thumbnail != null) body.put("thumbnail_file_id", thumbnail)
        return JSONObject().put("type", "tool-result").put("result", body)
    }

    private fun content(vararg parts: Any): JSONArray {
        val array = JSONArray()
        for (part in parts) array.put(part)
        return array
    }

    private fun chat(files: Any?): JSONObject {
        val record = JSONObject().put("id", "chat")
        if (files != null) record.put("files", files)
        return record
    }

    @Test fun `references keep exact part order with recording before thumbnail`() {
        val parts = content(file("a"), JSONObject().put("type", "text").put("text", "hi"),
            result("r", "t"), file(null, "AQI="), file("b"))
        assertEquals(listOf("a", "r", "t", "b"), parts.referencedChatFiles())
    }

    @Test fun `only object results with string ids establish a recording boundary`() {
        val stringified = JSONObject().put("type", "tool-result")
            .put("result", JSONObject().put("recording_file_id", "r").put("thumbnail_file_id", "t").toString())
        val parts = content(result(null, "t"), stringified, result(null), result(null).put("result", JSONObject().put("recording_file_id", 42)), JSONObject().put("type", "tool-call"))
        assertEquals(listOf("t"), parts.referencedChatFiles())
    }

    @Test fun `seed and earlier page preserve file order and reset removes stale inventory boundaries`() {
        val head = JSONObject().put("id", 8).put("role", "assistant").put("content", content(file("keep"), file("later")))
        val older = JSONObject().put("id", 7).put("role", "tool").put("content", content(result("video", "image")))
        fun page(row: JSONObject) = JSONObject().put("messages", content(row)).put("snapshot_version", 1)
        val seed = ConversationState.seed("chat", page(head))
        val all = seed.older(page(older), seed)
        fun evicted(state: ConversationState) = evictedChatFiles(state.messages.flatMap { it.fileIds }, setOf("keep"))
        assertEquals(emptySet<String>(), evicted(seed))
        assertEquals(setOf("video", "image"), evicted(all))
        val reset = all.frame("""[{"type":"history_reset","snapshot_version":2,"history_reset":{"from_message_id":8}}]""")
        assertEquals(emptySet<String>(), evicted(reset))
    }

    @Test fun `unknown data degrades to no references`() {
        assertEquals(emptyList<String>(), (null as JSONArray?).referencedChatFiles())
        assertEquals(emptyList<String>(), content().referencedChatFiles())
        assertEquals(emptyList<String>(), content("junk", JSONObject.NULL).referencedChatFiles())
        assertEquals(listOf("a"), content("junk", JSONObject.NULL, file("a")).referencedChatFiles())
    }

    @Test fun `a reference newer than the record stays protected while an older one evicts`() {
        assertEquals(emptySet<String>(), evictedChatFiles(listOf("a", "b"), setOf("a")))
        assertEquals(setOf("b"), evictedChatFiles(listOf("b", "a"), setOf("a")))
        assertEquals(setOf("b"), evictedChatFiles(listOf("b", "a"), chat(JSONArray().put(JSONObject().put("id", "a"))).linkedChatFiles()))
    }

    @Test fun `partial inventory evicts only files before the newest linked one`() {
        assertEquals(setOf("b"), evictedChatFiles(listOf("a", "b", "c"), setOf("a", "c")))
        assertEquals(emptySet<String>(), evictedChatFiles(listOf("a", "b", "c"), setOf("a", "b")))
    }

    @Test fun `no linked inventory evicts nothing`() {
        assertEquals(emptySet<String>(), evictedChatFiles(listOf("a", "b"), null))
        assertNull(chat(null).linkedChatFiles())
        assertNull(chat("not an array").linkedChatFiles())
        assertEquals(emptySet<String>(), evictedChatFiles(listOf("a"), chat(JSONArray()).linkedChatFiles()))
    }

    @Test fun `duplicates collapse into one eviction`() {
        assertEquals(setOf("a"), evictedChatFiles(listOf("a", "b", "a"), setOf("b")))
        assertEquals(emptySet<String>(), evictedChatFiles(listOf("a", "a"), setOf("a")))
        assertEquals(setOf("a"), evictedChatFiles(listOf("a", "a", "b"), setOf("b")))
    }

    @Test fun `malformed inventory is unknown not an empty record`() {
        assertNull(chat(JSONArray().put("junk")).linkedChatFiles())
        assertNull(chat(JSONArray().put(JSONObject().put("name", "x"))).linkedChatFiles())
        assertNull(chat(JSONArray().put(JSONObject().put("id", 7))).linkedChatFiles())
        assertEquals(setOf("a", "b"), chat(JSONArray()
            .put(JSONObject().put("id", "a")).put(JSONObject().put("id", "b").put("name", "f"))).linkedChatFiles())
    }
}
