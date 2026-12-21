package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class SkillInputTest {
    private val option = SkillOption(Skill(SkillSource.Project, "ship", "Publish"), "/ship")
    private fun insert(text: String, at: Int = text.length): ComposerDraft {
        val draft = ComposerDraft(text)
        return draft.insert(draft.trigger(at)!!, option)
    }

    @Test fun `trigger is caret relative and only matches the start of a token`() {
        assertNull(ComposerDraft("https://host/ship").trigger(17))
        assertNull(ComposerDraft("/done ").trigger(6))
        assertEquals(SlashTrigger(2, ""), ComposerDraft("a\n/").trigger(3))
        assertEquals(SlashTrigger(3, "org/c"), ComposerDraft("hi /org/c please").trigger(9))
        assertNull(insert("/ship").trigger(5))
    }

    @Test fun `closing whitespace is recognized with a batched IME suffix but not caret moves`() {
        val previous = insert("/s").changed("/ship ")
        val typed = previous.changed("/ship /docs ")
        val alias = SlashTrigger(6, "docs")
        assertEquals(alias, typed.closedAlias(previous.text, 12))
        assertEquals(alias, typed.closedAlias("/ship /do", 12))
        assertEquals(alias, typed.closedAlias("/ship /docs", 12))
        assertNull(typed.closedAlias(typed.text, 12))
        assertNull(typed.closedAlias("", 12))
    }

    @Test fun `skills remain ordered among nonblank text runs before attachments`() {
        val first = insert("a /sh now", 5)
        val next = first.changed(first.text + " /s")
        val second = SkillOption(Skill(SkillSource.Personal, "prep", "Prepare"), "/prep")
        val draft = next.insert(next.trigger(next.text.length)!!, second)
        val input = TurnInput(draft.text, skills = draft.skills, files = listOf(UploadedFile.Chat("f")))
        ConversationRequests("https://coder.example.com".toHttpUrl(), "c").send(input, emptyList()).assertBody(
            """{"mcp_server_ids":[],"content":[{"type":"text","text":"a "},
               {"type":"skill-invocation","skill_source":"project","skill_name":"ship"},
               {"type":"text","text":" now "},{"type":"skill-invocation","skill_source":"personal","skill_name":"prep"},
               {"type":"file","file_id":"f"}]}""")
        assertEquals("a  now /prep", draft.dropSkills(setOf(SkillSource.Project)).text)
    }

    @Test fun `edits before a chip shift it and edits inside remove the invocation`() {
        val draft = insert("/s")
        val shifted = draft.changed("do /ship")
        assertEquals(3, shifted.skills.single().start)
        assertTrue(shifted.changed("do /skip").skills.isEmpty())
        assertEquals(shifted.skills, shifted.changed("do /ship now").skills)
        val restored = draft.restoredWith(shifted)
        assertEquals("/ship\n\ndo /ship", restored.text)
        assertEquals(listOf(0, 10), restored.skills.map { it.start })
    }

    @Test fun `retyping the same skill cannot silently invoke it twice`() {
        val draft = insert("/s").changed("/ship /ship ")
        val trigger = draft.trigger(11)!!
        assertEquals(draft, draft.insert(trigger, option))
    }

    @Test fun `limit rejects the ninth invocation and preserves existing content`() {
        var draft = ComposerDraft()
        repeat(9) {
            draft = draft.changed(draft.text + " /s")
            draft = draft.insert(draft.trigger(draft.text.length)!!,
                SkillOption(Skill(SkillSource.Personal, "step$it", ""), "/step$it"))
        }
        assertEquals(8, draft.skills.size)
        assertTrue(draft.text.endsWith(" /s"))
    }

    @Test fun `expanding a skill next to a queued line reference cannot put the reference inside the skill`() {
        val ref = FileReference("main.go", 42, 42, "a()")
        val draft = ComposerDraft("/s", comments = listOf(LineComment(ref, position = 2)))
        val inserted = draft.insert(draft.trigger(2)!!, option)
        val parts = TurnInput(inserted.text, skills = inserted.skills, comments = inserted.comments).content()
        assertEquals("ship", parts.getJSONObject(0).getString("skill_name"))
        assertEquals("main.go", parts.getJSONObject(1).getString("file_name"))
    }

    @Test fun `a chip tap in nonempty text inserts at the caret and reuses one trailing space`() {
        val mid = ComposerDraft("hello world").insertSkill(5, 5, option)
        assertEquals("hello/ship world", mid.draft.text)
        assertEquals(listOf(5), mid.draft.skills.map { it.start })
        assertEquals(11, mid.caret)
        assertFalse(mid.atLimit)
        val tail = ComposerDraft("hello world").insertSkill(11, 11, option)
        assertEquals("hello world/ship ", tail.draft.text)
        assertEquals(17, tail.caret)
    }

    @Test fun `a chip tap replaces the selection and keeps prefix, suffix and offsets`() {
        val draft = ComposerDraft("keep this tail")
        val result = draft.insertSkill(5, 9, option)
        assertEquals("keep /ship tail", result.draft.text)
        assertEquals(11, result.caret)
        val duplicated = ComposerDraft("/ship note", skills = listOf(
            SkillInvocation(0, "/ship", SkillSource.Project, "ship"))).insertSkill(2, 4, option)
        assertFalse(duplicated.atLimit)
        assertEquals("/sp note", duplicated.draft.text)
        assertTrue(duplicated.draft.skills.isEmpty())
        assertEquals(2, duplicated.caret)
    }

    @Test fun `rejecting a duplicate removes only selected text even next to an identical alias`() {
        val draft = ComposerDraft("/ship /ship ", skills = listOf(
            SkillInvocation(6, "/ship", SkillSource.Project, "ship")))
        val result = draft.insertSkill(0, 6, option)
        assertEquals("/ship ", result.draft.text)
        assertEquals(listOf(draft.skills.single().copy(start = 0)), result.draft.skills)
        assertEquals(0, result.caret)
        assertFalse(result.atLimit)
    }

    @Test fun `rejecting a duplicate inside its own alias leaves the invocation intact`() {
        val draft = insert("/ship")
        assertEquals(SkillChipResult(draft, 2), draft.insertSkill(2, 2, option))
    }

    @Test fun `changing project removes the invocation and leaves an identical literal unbound`() {
        val draft = ComposerDraft("/ship/ship", skills = listOf(
            SkillInvocation(0, "/ship", SkillSource.Project, "ship")))
        assertEquals(ComposerDraft("/ship"), draft.dropSkills(setOf(SkillSource.Project)))
    }

    @Test fun `the ninth chip tap warns, removes only the selection and adds no invocation`() {
        var draft = ComposerDraft()
        repeat(8) {
            draft = draft.changed(draft.text + " /s")
            draft = draft.insert(draft.trigger(draft.text.length)!!,
                SkillOption(Skill(SkillSource.Personal, "step$it", ""), "/step$it"))
        }
        val grown = draft.changed(draft.text + " tail")
        val from = grown.text.length - 5
        val result = grown.insertSkill(from, grown.text.length, option)
        assertTrue(result.atLimit)
        assertEquals(draft.text, result.draft.text)
        assertEquals(draft.skills, result.draft.skills)
        assertEquals(from, result.caret)
    }

    @Test fun `a chip tap in mixed content keeps spans, references and part order`() {
        val second = SkillOption(Skill(SkillSource.Personal, "prep", "Prepare"), "/prep")
        val ref = FileReference("main.go", 42, 42, "a()")
        val draft = ComposerDraft("/ship fix it", skills = listOf(
            SkillInvocation(0, "/ship", SkillSource.Project, "ship")),
            comments = listOf(LineComment(ref, position = 12)))
        val result = draft.insertSkill(6, 6, second)
        assertEquals("/ship /prep fix it", result.draft.text)
        assertEquals(listOf(0, 6), result.draft.skills.map { it.start })
        assertEquals(listOf(18), result.draft.comments.map { it.position })
        assertEquals(12, result.caret)
        val parts = TurnInput(result.draft.text, skills = result.draft.skills,
            comments = result.draft.comments).content()
        assertEquals("ship", parts.getJSONObject(0).getString("skill_name"))
        assertEquals("prep", parts.getJSONObject(1).getString("skill_name"))
        assertEquals(" fix it", parts.getJSONObject(2).getString("text"))
        assertEquals("main.go", parts.getJSONObject(3).getString("file_name"))
    }

    @Test fun `a pending comment and the next paragraph share one text part with a single newline`() {
        val ref = FileReference("main.go", 42, 42, "a()")
        val comment = LineComment(ref, "Use the injected clock")
        val withText = TurnInput("Include tests", comments = listOf(comment)).content()
        assertEquals(2, withText.length())
        assertEquals("Use the injected clock\nInclude tests", withText.getJSONObject(1).getString("text"))
    }
}
