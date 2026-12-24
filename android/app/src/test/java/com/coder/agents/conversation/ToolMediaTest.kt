package com.coder.agents.conversation

import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ToolMediaTest {
    private val pixel = "iVBORw0KGgo="

    private fun result(tool: String, result: String, fields: String = ""): ToolResult =
        MessageContent().append(JSONObject("""{"type":"tool-result","tool_call_id":"call","tool_name":"$tool","result":$result$fields}"""),
            streaming = false).results.getValue("call")

    @Test fun `an image of an MCP tool leaves the text output`() = runTest {
        val row = result("shot__take", """{"data":"$pixel","mime_type":"Image/JPG; q=1","text":"done","width":2}""", ""","is_media":true""")
        val media = row.media!!
        assertEquals("image/jpeg", media.type)
        assertEquals("done", media.text)
        assertEquals(8, media.file!!.bytes { fail(); ByteArray(0) }.size)
        assertEquals("attachment.jpg", media.file.downloadName)
        assertEquals("call#12", media.file.cacheKey)
        assertFalse(row.value!!.raw.contains(pixel))
        assertEquals(2, row.value.fields()!!.getInt("width"))
    }

    @Test fun `only a result the server flags is media`() {
        val plain = """{"data":"$pixel","mime_type":"image/png"}"""
        assertNull(result("query", plain).media)
        assertTrue(result("query", plain).value!!.raw.contains(pixel))
        assertNull(result("query", """{"data":"$pixel"}""", ""","is_media":true""").media)
        assertNull(result("query", "\"text\"", ""","is_media":true""").media)
    }

    @Test fun `media without a preview keeps its type and text`() {
        for (type in listOf("audio/wav", "image/svg+xml")) {
            val media = result("query", """{"data":"$pixel","mime_type":"$type","text":"t"}""", ""","is_media":true""").media!!
            assertEquals(ToolMedia(type, null, "t"), media)
        }
    }

    @Test fun `computer returns its screenshot in a record or in blocks`() {
        val record = result("computer", """{"data":"$pixel","text":"ok"}""")
        assertEquals("image/png", record.media!!.type)
        assertEquals("ok", record.media.text)
        assertEquals("out", result("computer", """{"data":"$pixel","output":"out"}""").media!!.text)
        assertEquals("Screenshot.png", record.media.file!!.downloadName)
        val blocks = result("computer", """[{"type":"text","text":"ok"},{"type":"image","data":"$pixel","mime_type":"image/webp"}]""")
        assertEquals("image/webp", blocks.media!!.type)
        assertEquals("ok", blocks.media.text)
        assertFalse(blocks.value!!.raw.contains(pixel))
        assertNull(result("computer", """{"text":"ok"}""").media)
        assertNull(result("computer", """{"data":"$pixel","attachment_file_id":"f"}""").media)
    }
}
