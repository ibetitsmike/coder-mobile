package com.coder.agents.ui

import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.LocalFile
import com.coder.agents.conversation.chatFileLimit
import org.junit.Assert.*
import org.junit.Test

class ClipTransferTest {
    private class Part(private val text: String, private val size: Long? = null) : LocalFile {
        var reads = 0
        override fun describe() = FileInfo("note.txt", "text/plain", size)
        override fun open() = text.byteInputStream().also { reads++ }
    }

    @Test fun `temporary grant ends only after all parts have independent copies`() {
        var releases = 0
        val clip = ClipTransfer(2) { releases++ }
        val first = Part("雪")
        val second = Part("Another")
        val snapshot = clip.capture(first, first.describe())!!
        assertEquals(0, releases)
        assertEquals(3L, snapshot.info.size)
        assertArrayEquals("Another".toByteArray(), clip.capture(second, second.describe())!!.bytes)
        assertEquals(1, releases)
        assertArrayEquals("雪".toByteArray(), snapshot.bytes)
        assertEquals(1, first.reads)
    }

    @Test fun `snapshot budget is shared across files and never trusts a reported length`() {
        val clip = ClipTransfer(3) { fail("a streaming part still needs the grant") }
        val full = Part("a".repeat(chatFileLimit - 1))
        val known = Part("large", 5)
        val unknown = Part("still large", 1)
        assertEquals(chatFileLimit - 1, clip.capture(full, full.describe())!!.bytes.size)
        assertNull(clip.capture(known, known.describe()))
        assertEquals(0, known.reads)
        assertNull(clip.capture(unknown, unknown.describe()))
        assertEquals(1, unknown.reads)
    }
}
