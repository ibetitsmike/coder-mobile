package com.coder.agents.conversation

import java.util.Base64
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ChatAttachmentTest {
    private fun file(media: String, name: String? = null, id: String? = null, data: String? = "AQI="): ChatAttachment {
        val part = JSONObject().put("type", "file").put("media_type", media).put("name", name).put("file_id", id).put("data", data)
        val block = MessageContent().append(part, streaming = true).blocks.single() as MessageBlock.Reference
        return requireNotNull(block.attachment)
    }

    private fun parts(text: String, limit: Int = 4096) = textRanges(text, limit).map(text::substring)

    @Test fun `empty parts disappear and remote IDs win over inline data`() = runBlocking {
        val empty = JSONObject().put("type", "file").put("file_id", "").put("data", "")
        assertTrue(MessageContent().append(empty, false).blocks.isEmpty())
        val remote = file("text/markdown", " notes ", "md")
        assertEquals("notes", remote.name)
        assertArrayEquals(byteArrayOf(7), remote.bytes { id -> assertEquals("md", id); byteArrayOf(7) })
        assertArrayEquals(byteArrayOf(1, 2), file("text/plain").bytes { error("unexpected GET") })
    }

    @Test fun `refuses invalid IDs invalid base64 and over-limit inline files`() {
        val tooLarge = Base64.getEncoder().encodeToString(ByteArray(chatFileLimit + 1))
        for (bad in listOf(file("image/png", id = "../file"), file("text/plain", data = "%%"), file("text/plain", data = tooLarge))) {
            assertThrows(IllegalArgumentException::class.java) { runBlocking { bad.bytes { error("unexpected GET") } } }
        }
    }

    @Test fun `preview kind follows media not the extension and SVG stays download only`() {
        for (media in listOf("text/plain", "text/markdown", "text/csv", "application/json")) {
            val text = file(media, "photo.jpg")
            assertTrue(text.media.previewText)
            assertFalse(text.media.rasterImage)
            assertEquals("photo.jpg", text.downloadName)
        }
        val svg = file("image/svg+xml", "graph.png")
        assertFalse(svg.media.rasterImage)
        assertFalse(svg.media.previewText)
        assertEquals("SVG", svg.badge)
        assertFalse(file(unknownMedia, "notes.txt").media.previewText)
    }

    @Test fun `safe save hints preserve extensions and supply missing ones`() {
        assertEquals("attachment.png", file("image/png").downloadName)
        assertEquals("attachment.bin", file(unknownMedia).downloadName)
        assertEquals("blob", file(unknownMedia, "blob").downloadName)
        assertEquals("daily notes.md", file("text/markdown", "daily notes").downloadName)
        assertEquals(".env", file("text/plain", ".env").downloadName)
        assertEquals("雪.jpg", file("image/jpeg", "../\\雪\n\u202e").downloadName)
        assertEquals("attachment.pdf", file("application/pdf", "..").downloadName)
        assertEquals("PPTX", file("application/vnd.openxmlformats-officedocument.presentationml.presentation").badge)
    }

    @Test fun `a snippet is one short line that never splits an emoji`() {
        assertEquals("# Title - one two", textSnippet("  # Title\n\n- one\t two \n"))
        assertEquals("ab\uD83D\uDE00", textSnippet("ab\uD83D\uDE00cd", length = 3))
        assertEquals("", textSnippet(" \n "))
    }

    @Test fun `long text splits after lines and keeps every character`() {
        assertEquals(listOf("one", "two"), parts("one\ntwo", limit = 5))
        assertEquals(listOf("one\ntwo"), parts("one\ntwo", limit = 7))
        assertEquals(listOf("abc", "\uD83D\uDE00d"), parts("abc\uD83D\uDE00d", limit = 4))
        assertTrue(parts("").isEmpty())
        val log = List(500) { "line $it" }.joinToString("\n")
        assertEquals(log, parts(log, limit = 100).joinToString("\n"))
    }

    @Test fun `images text PDFs and videos open in the app and other files download`() {
        for (media in listOf("image/png", "text/csv", "application/json", "application/pdf", "video/mp4")) assertTrue(media, media.viewable)
        for (media in listOf("image/svg+xml", "application/zip", unknownMedia)) assertFalse(media, media.viewable)
    }

    @Test fun `a file sent into the workspace keeps its name path and size`() {
        val part = JSONObject().put("type", "workspace-file-reference").put("workspace_file_path", "/home/coder/demo.mp4")
            .put("workspace_file_name", "demo.mp4").put("workspace_file_size", 18_400_000L)
        val block = MessageContent().append(part, streaming = false).blocks.single() as MessageBlock.Reference
        assertEquals(WorkspaceUpload("demo.mp4", "/home/coder/demo.mp4", 18_400_000L), block.upload)
        assertEquals("demo.mp4", block.label)
        assertTrue(MessageContent().append(part, streaming = true).blocks.isEmpty())
        part.remove("workspace_file_name")
        assertEquals("demo.mp4", (MessageContent().append(part, false).blocks.single() as MessageBlock.Reference).upload?.name)
    }
}
