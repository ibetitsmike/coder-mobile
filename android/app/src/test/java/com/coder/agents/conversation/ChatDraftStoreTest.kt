package com.coder.agents.conversation

import java.io.IOException
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ChatDraftStoreTest {
    private var saved: String? = null
    private fun store() = ChatDraftStore({ saved?.let(::JSONObject) }, { saved = it?.toString() })

    @Test fun `a fresh visit restores exact text chips and uploaded references only for the matching chat`() = runTest {
        val photo = DraftFile(null, FileInfo("photo.png", "image/png"), UploadedFile.Chat("photo"))
        val workspace = DraftFile(null, FileInfo("code.zip", "application/zip", 30L),
            UploadedFile.Workspace("/code.zip", "code.zip", 30L, "application/zip", "w"))
        val draft = ComposerDraft(" /test\n  ", "model", "medium", listOf(photo, workspace),
            listOf(SkillInvocation(1, "/test", SkillSource.Personal, "test")),
            comments = listOf(LineComment(FileReference("a.kt", 1, 2, "code"), "why?", 7)))
        val first = store()
        first.save("one", draft)
        first.save("two", ComposerDraft("other"))
        val next = store()
        assertEquals(draft, next.load("one"))
        assertEquals(ComposerDraft("other"), next.load("two"))
        assertNull(next.load("three"))
        next.save("one", draft.forWorkspace(null))
        assertEquals(listOf(photo), store().load("one")!!.forWorkspace("another").files)
        assertEquals(draft, store().load("one")!!.forWorkspace("w"))
        next.save("one", ComposerDraft())
        assertNull(store().load("one"))
        assertEquals("other", store().load("two")!!.text)
        next.clear()
        next.save("two", draft)
        assertNull(saved)
    }

    @Test fun `unavailable storage and corrupt chip ranges cannot block a chat`() = runTest {
        val unavailable = ChatDraftStore({ throw IOException() }, { throw IOException() })
        assertNull(unavailable.load("chat"))
        unavailable.save("chat", ComposerDraft("hello"))
        store().save("chat", ComposerDraft("hello", files = listOf(DraftFile(TestFile("image/png")))))
        assertEquals(ComposerDraft("hello"), store().load("chat"))
        saved = """{"chat":{"text":"hello","skills":[{"skill_source":"personal","skill_name":"test","alias":"/test","start":40}],"files":[]}}"""
        assertNull(store().load("chat"))
    }
}
