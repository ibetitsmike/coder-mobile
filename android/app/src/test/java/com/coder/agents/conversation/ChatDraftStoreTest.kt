package com.coder.agents.conversation

import java.io.IOException
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assert.assertSame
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

    @Test fun `accounts that save at the same time keep their own drafts, and an ended one saves nothing more`() = runTest {
        val disk = mutableMapOf<String, String>()
        val stores = DraftStores({ name -> disk[name]?.let(::JSONObject) }) { name, data ->
            yield()
            if (data == null) disk -= name else disk[name] = data.toString()
        }
        val first = stores.of("first")
        first.save("chat", ComposerDraft("one"))
        val second = stores.of("second")
        // The same chat ID, as two users of one deployment can have.
        listOf(launch { second.save("chat", ComposerDraft("two")) }, launch { first.save("chat", ComposerDraft("one, late")) }).joinAll()
        assertSame(first, stores.of("first"))
        assertEquals("one, late", stores.of("first").load("chat")?.text)
        assertEquals("two", second.load("chat")?.text)

        listOf(launch { stores.end("first") }, launch { first.save("chat", ComposerDraft("after the end")) }).joinAll()
        first.save("new-chat", ComposerDraft("after the end"))
        assertEquals(setOf("second"), disk.keys)
        assertNull(stores.of("first").load("chat"))

        disk["closed"] = disk.getValue("second")
        stores.end("closed")
        assertEquals(setOf("second"), disk.keys)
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
