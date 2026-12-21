package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MessageCopyTest {
    private fun text(value: String) = JSONObject().put("type", "text").put("text", value)
    private val tool = JSONObject("""{"type":"tool-call","tool_name":"read_file","tool_call_id":"r"}""")
    private val source = JSONObject("""{"type":"source","url":"https://example.com"}""")
    private val reasoning = JSONObject("""{"type":"reasoning","text":"not for the clipboard"}""")

    private fun rows(vararg parts: JSONObject, role: String = "assistant", fold: Boolean = false): List<TranscriptRow> {
        val message = ChatMessage(1, role, JSONArray(parts.toList()).content())
        return Transcript(listOf(message)).rows(MessageContent(), fold)
    }

    @Test fun `copy original Markdown including internal whitespace but never reasoning or citation titles`() {
        val result = rows(text("  "), text("**one**"), tool, text("\n\n"), reasoning, text("`two` "), source, fold = true)
        assertNull(result.first().copyText)
        assertEquals("**one**\n\n`two` ", result.last().copyText)
        assertEquals("**one**", rows(text("**one**"), source).single().copyText)
        assertEquals("  user ", rows(text("  user "), role = "user").single().copyText)
    }

    @Test fun `no copy under tools thinking attachments or a live response`() {
        for (end in listOf(tool, reasoning)) assertNull(rows(text("answer"), end).single().copyText)
        for (type in listOf("file", "workspace-file-reference")) {
            val file = JSONObject().put("type", type).put("file_id", "sample")
            assertNull(rows(file, text("caption"), role = "user").single().copyText)
        }
        val live = MessageContent().append(text("answer"), streaming = true)
        assertNull(Transcript(emptyList()).rows(live, false).single().copyText)
    }
}
