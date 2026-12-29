package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test

class PromptHistoryTest {
    private val origin = "https://coder.example.com:8443/".toHttpUrl()
    private val requests = ConversationRequests(origin, "chat-1")
    private val blank = ComposerDraft()

    @Test fun `prompts endpoint stays on the chat URL with the capped limit`() {
        assertEquals("https://coder.example.com:8443/api/v2/chats/chat-1/prompts?limit=500",
            requests.prompts().toString())
    }

    @Test fun `prompts decode verbatim newest first without sorting trimming or dedup`() {
        val body = """{"prompts":[{"id":3,"text":" third "},{"id":2,"text":"second"},{"id":1,"text":"second"}]}"""
        assertEquals(listOf(" third ", "second", "second"), parsePrompts(body))
        assertEquals(emptyList<String>(), parsePrompts("""{"prompts":[]}"""))
        assertThrows(JSONException::class.java) { parsePrompts("""{"messages":[]}""") }
        assertThrows(JSONException::class.java) { parsePrompts("""{"prompts":[{"id":1}]}""") }
        assertThrows(JSONException::class.java) { parsePrompts("""{"prompts":["first"]}""") }
        assertThrows(JSONException::class.java) { parsePrompts("""{"prompts":[{"text":null}]}""") }
        assertThrows(JSONException::class.java) { parsePrompts("""{"prompts":[{"text":123}]}""") }
    }

    @Test fun `first up snapshots newest prompt and the whitespace draft`() {
        val cycle = PromptCycle.idle.up(listOf("newest", "older"), ComposerDraft(text = " \n\t "))
        assertEquals("newest", cycle.value)
        assertEquals(" \n\t ", cycle.escape().restore)
    }

    @Test fun `up is a no-op for extras nonempty drafts or empty history`() {
        val history = listOf("newest")
        val idle = PromptCycle.idle
        assertSame(idle, idle.up(history, ComposerDraft(text = "hello")))
        assertSame(idle, idle.up(history, ComposerDraft(files = listOf(DraftFile(null, result = UploadedFile.Chat("f"))))))
        assertSame(idle, idle.up(history, ComposerDraft(comments = listOf(LineComment(FileReference("f", 1, 1, ""))))))
        assertSame(idle, idle.up(history, ComposerDraft(skills = listOf(
            SkillInvocation(0, "/x", SkillSource.Personal, "x")))))
        assertSame(idle, idle.up(emptyList(), blank))
    }

    @Test fun `the draft check agrees with the first up arrow`() {
        val drafts = listOf(
            ComposerDraft(),
            ComposerDraft(text = " \n\t "),
            ComposerDraft(text = "hello"),
            ComposerDraft(files = listOf(DraftFile(null, result = UploadedFile.Chat("f")))),
            ComposerDraft(comments = listOf(LineComment(FileReference("f", 1, 1, "")))),
            ComposerDraft(skills = listOf(SkillInvocation(0, "/x", SkillSource.Personal, "x"))),
        )
        for (draft in drafts) {
            assertEquals(draft.canCyclePrompt, PromptCycle.idle.up(listOf("newest"), draft).value != null)
        }
    }

    @Test fun `cycling walks a frozen snapshot ignoring later list changes`() {
        val history = mutableListOf("newest", "middle", "oldest")
        val cycle = PromptCycle.idle.up(history, blank)
        history[0] = "changed"
        assertEquals("middle", cycle.up(history, blank).value)
        val oldest = cycle.up(history, blank).up(history, blank)
        assertEquals("oldest", oldest.value)
        assertSame(oldest, oldest.up(history, blank))
    }

    @Test fun `up clamps at the oldest prompt and down returns to the newest then restores`() {
        val cycle = PromptCycle.idle.up(listOf("newest", "older"), blank)
        val oldest = cycle.up(listOf("newest", "older"), blank).up(listOf("newest", "older"), blank)
        assertEquals("older", oldest.value)
        assertSame(oldest, oldest.up(listOf("newest", "older"), blank))
        assertEquals("newest", oldest.down().value)
        val exited = oldest.down().down()
        assertEquals("", exited.restore)
        assertEquals(null, exited.value)
    }

    @Test fun `escape restores the saved draft and a later cycle starts fresh`() {
        val exited = PromptCycle.idle.up(listOf("newest"), ComposerDraft(text = "  \n ")).escape()
        assertEquals("  \n ", exited.restore)
        assertSame(PromptCycle.idle, PromptCycle.idle.escape())
        val restarted = exited.up(listOf("first", "second"), blank)
        assertEquals("first", restarted.value)
        assertEquals("", restarted.escape().restore)
        assertEquals(null, restarted.escape().value)
    }

    @Test fun `prompt reuse is bounded by revision and thirty seconds`() {
        val cache = CachedPrompts(4, 10, listOf("prompt"))
        assertEquals(false, cache.fresh(4, 9))
        assertEquals(true, cache.fresh(4, 10))
        assertEquals(false, cache.fresh(5, 10))
        assertEquals(true, cache.fresh(4, 30_000_000_009))
        assertEquals(false, cache.fresh(4, 30_000_000_010))
    }
}
