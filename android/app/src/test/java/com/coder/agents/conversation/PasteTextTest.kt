package com.coder.agents.conversation

import java.time.LocalDateTime
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PasteTextTest {
    private val now = LocalDateTime.of(2026, 12, 19, 13, 6, 8)

    @Test fun `small text stays inline and thresholds use utf16 length and trailing newlines`() {
        assertNull(pastedAttachment(""))
        assertNull(pastedAttachment("one line"))
        assertNull(pastedAttachment("x\n".repeat(8)))
        assertNotNull(pastedAttachment("x\n".repeat(9)))
        assertNull(pastedAttachment("a".repeat(999)))
        assertNotNull(pastedAttachment("a".repeat(1000)))
        assertNotNull(pastedAttachment("\uD83D\uDE00".repeat(500)))
        assertNull(pastedAttachment("\uD83D\uDE00".repeat(499)))
    }

    @Test fun `attachment names use local ascii time and carry exact utf8 bytes and size`() {
        val text = "雪 branch\n".repeat(9)
        val file = pastedAttachment(text, now)!!
        assertNotNull(file.info)
        val info = file.info!!
        assertEquals("pasted-text-2026-12-19-13-06-08.txt", info.name)
        assertEquals("text/plain", info.media)
        assertEquals(text.toByteArray(Charsets.UTF_8).size.toLong(), info.size)
        val file2 = pastedAttachment("x\n".repeat(9), LocalDateTime.of(2026, 1, 2, 3, 4, 5))!!
        assertEquals("pasted-text-2026-01-02-03-04-05.txt", file2.info!!.name)
    }

    @Test fun `source reopens and replays the same utf8 bytes`() {
        val text = "雪 branch\n".repeat(9)
        val file = pastedAttachment(text, now)!!
        val expected = text.toByteArray(Charsets.UTF_8)
        repeat(2) {
            assertArrayEquals(expected, file.source!!.open().use { it.readBytes() })
        }
        assertTrue(file.uploading)
        assertFalse(file.workspace)
        assertEquals("text/plain", file.source!!.describe().media)
    }
}
