package com.coder.agents.ui

import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.MessageContent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class QueuedMessagesTest {
    private fun text(value: String) = MessageContent(blocks = listOf(MessageBlock.Text(value, reasoning = false, narration = false)))

    @Test fun `text only message previews its first line`() {
        val preview = queuedPreview(text("Fix the flaky test\nthen rerun the suite"))
        assertEquals(listOf(QueuePreviewPart.Text("Fix the flaky test")), preview.parts)
        assertTrue(preview.truncated)
    }

    @Test fun `message without a break is not truncated`() {
        val preview = queuedPreview(text("Fix the flaky test"))
        assertEquals(listOf(QueuePreviewPart.Text("Fix the flaky test")), preview.parts)
        assertFalse(preview.truncated)
    }

    @Test fun `skill chips stay in document order`() {
        val content = MessageContent(
            blocks = listOf(
                MessageBlock.Reference("skill-invocation", "deploy"),
                MessageBlock.Text("ship it\nmore", reasoning = false, narration = false),
                MessageBlock.Reference("skill-invocation", "verify"),
            ),
        )
        val preview = queuedPreview(content)
        assertEquals(listOf(QueuePreviewPart.Chip("deploy"), QueuePreviewPart.Text("ship it")), preview.parts)
        assertTrue(preview.truncated)
    }

    @Test fun `file parts leave no preview text`() {
        val content = MessageContent(blocks = listOf(MessageBlock.Reference("file", "notes.txt")))
        val preview = queuedPreview(content)
        assertTrue(preview.parts.isEmpty())
        assertFalse(preview.truncated)
    }

    @Test fun `whitespace only text shows no preview`() {
        val preview = queuedPreview(text("  \n "))
        assertTrue(preview.parts.isEmpty())
    }

    @Test fun `leading whitespace of the first line is trimmed`() {
        val preview = queuedPreview(text("   indented start"))
        assertEquals(listOf(QueuePreviewPart.Text("indented start")), preview.parts)
    }

    @Test fun `reasoning blocks never reach the preview`() {
        val content = MessageContent(blocks = listOf(MessageBlock.Text("thinking", reasoning = true, narration = false)))
        assertTrue(queuedPreview(content).parts.isEmpty())
    }
}
