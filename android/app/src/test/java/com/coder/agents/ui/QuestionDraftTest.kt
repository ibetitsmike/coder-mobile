package com.coder.agents.ui

import com.coder.agents.conversation.AnswerOption
import com.coder.agents.conversation.QuestionAnswer
import com.coder.agents.conversation.ToolQuestion
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class QuestionDraftTest {
    private fun ask(name: String, options: Int = 2) =
        ToolQuestion("", name, List(options) { AnswerOption("$it", "") })

    @Test fun `another question keeps the given answers and the page, and opens the card`() {
        val draft = QuestionDraft("1", listOf(ask("a"), ask("b", options = 0)))
        assertEquals(listOf(QuestionAnswer(0), QuestionAnswer(null)), draft.answers.toList())
        draft.answers[0] = QuestionAnswer(1)
        draft.answers[1] = QuestionAnswer(null, "typed")
        draft.index = 1
        draft.collapsed = true
        val next = QuestionDraft("2", listOf(ask("a"), ask("b", options = 0), ask("c")), draft)
        assertEquals(listOf(QuestionAnswer(1), QuestionAnswer(null, "typed"), QuestionAnswer(0)), next.answers.toList())
        assertEquals(1, next.index)
        assertFalse(next.collapsed)
    }

    @Test fun `a secret set can page without an answer`() {
        val draft = QuestionDraft("1", listOf(ask("a").copy(secret = true), ask("b")))
        draft.answers[0] = QuestionAnswer(null)
        assertTrue(draft.canGoToNextQuestion)
        draft.index = 1
        assertFalse(draft.canGoToNextQuestion)
    }

    @Test fun `an ordinary set needs an answer before paging`() {
        val draft = QuestionDraft("1", listOf(ask("a"), ask("b")))
        draft.answers[0] = QuestionAnswer(null)
        assertFalse(draft.canGoToNextQuestion)
        draft.answers[0] = QuestionAnswer(0)
        assertTrue(draft.canGoToNextQuestion)
    }

    @Test fun `a page that moved starts again at the first question`() {
        val draft = QuestionDraft("1", listOf(ask("a"), ask("b"))).apply { index = 1 }
        assertEquals(0, QuestionDraft("2", listOf(ask("b"), ask("c")), draft).index)
        assertEquals(0, QuestionDraft("2", listOf(ask("c")), draft).index)
    }
}
