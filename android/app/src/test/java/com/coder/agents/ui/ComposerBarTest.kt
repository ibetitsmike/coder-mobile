package com.coder.agents.ui

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.coder.agents.conversation.ComposerDraft
import com.coder.agents.conversation.SkillInvocation
import com.coder.agents.conversation.SkillSource
import org.junit.Assert.assertEquals
import org.junit.Test

class ComposerBarTest {
    @Test fun `context tone follows compaction and critical thresholds`() {
        assertEquals(ContextTone.Normal, contextTone(null, 80.0))
        assertEquals(ContextTone.Normal, contextTone(89.9, null))
        assertEquals(ContextTone.Warning, contextTone(90.0, null))
        assertEquals(ContextTone.Warning, contextTone(72.0, 80.0))
        assertEquals(ContextTone.Critical, contextTone(95.0, 80.0))
    }

    @Test fun `dictation previews from the original draft without duplicating words or moving skills`() {
        val draft = ComposerDraft("/docs", skills = listOf(SkillInvocation(0, "/docs", SkillSource.Personal, "docs")))
        assertEquals(draft, draft.dictated(""))
        assertEquals("/docs look", draft.dictated("look").text)
        assertEquals(draft.copy(text = "/docs look up"), draft.dictated("look up"))
        assertEquals("/docs\nnext", draft.copy(text = "/docs\n").dictated("next").text)
        assertEquals("start", ComposerDraft().dictated("start").text)
    }

    @Test fun `hardware line break replaces a reverse selection and places caret before the suffix`() {
        val input = TextFieldValue("left old right", TextRange(9, 4))
        assertEquals(TextFieldValue("left\nright", TextRange(5)), input.insertAtSelection("\n"))
        assertEquals(TextFieldValue("left\n\nright", TextRange(6)), input.insertAtSelection("\n").insertAtSelection("\n"))
    }

    @Test fun `inline paste replaces the selection without losing the suffix or UTF16 caret`() {
        val input = TextFieldValue("replace this here", TextRange(12, 8))
        val pasted = input.insertAtSelection("雪\n\uD83D\uDE00")
        assertEquals(TextFieldValue("replace 雪\n\uD83D\uDE00 here", TextRange(12)), pasted)
        assertEquals("replace 雪\n\uD83D\uDE00! here", pasted.insertAtSelection("!").text)
    }
}
