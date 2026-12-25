package com.coder.agents

import com.coder.agents.conversation.DraftFile
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.LocalFile
import org.junit.Assert.*
import org.junit.Test

class IncomingShareTest {
    @Test fun `a page keeps its title above the link`() {
        assertEquals("Coder\nhttps://coder.com/docs", sharedText(" https://coder.com/docs ", " Coder "))
        assertEquals("https://coder.com", sharedText("https://coder.com", null))
        assertEquals("https://coder.com", sharedText("https://coder.com", "https://coder.com"))
        assertEquals("See https://coder.com", sharedText("See https://coder.com", "Coder"))
        assertEquals("  plain text\n", sharedText("  plain text\n", "Note"))
        assertEquals("", sharedText("", "report.pdf"))
    }

    @Test fun `ten pictures and ten other files fit in one share`() {
        fun files(count: Int, media: String) = List(count) {
            DraftFile(object : LocalFile {
                override fun describe() = FileInfo("a", media)
                override fun open() = throw AssertionError()
            }, FileInfo("a", media), deferred = true)
        }
        assertFalse((files(10, "image/png") + files(10, "application/zip")).sharesTooMany())
        assertTrue(files(11, "image/png").sharesTooMany())
        assertTrue(files(11, "image/svg+xml").sharesTooMany())
    }
}
