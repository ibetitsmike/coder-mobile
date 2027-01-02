package com.coder.agents.chats

import androidx.compose.runtime.saveable.SaverScope
import com.coder.agents.auth.SessionExpired
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectInstructionsTest {
    private val project = ChatProject("p", "Storefront", organization = "org", update = true)

    private class Source(var saved: String = "Saved") : ProjectInstructionsSource {
        var failure: Exception? = null
        var gate: CompletableDeferred<Unit>? = null
        override suspend fun projectInstructions(project: ChatProject): String {
            val answer = saved
            gate?.await()
            failure?.let { throw it }
            return answer
        }
        override suspend fun saveProjectInstructions(project: ChatProject, instructions: String): String {
            failure?.let { throw it }
            saved = sanitizePrompt(instructions)
            return saved
        }
        override suspend fun deleteProjectInstructions(project: ChatProject) {
            failure?.let { throw it }
            saved = ""
        }
    }

    private fun model(source: Source) = ProjectInstructionsModel(source, project)

    @Test fun `the requests put the raw draft and delete the instructions`() {
        val requests = ProjectInstructionsRequests("https://coder.example.com".toHttpUrl(), project)
        assertEquals("/api/experimental/organizations/org/chats/projects/p/instructions", requests.url.encodedPath)
        val save = requests.save(" raw\u200B ")
        assertEquals("PUT", save.method)
        val body = JSONObject(Buffer().also { save.body!!.writeTo(it) }.readUtf8())
        assertEquals(" raw\u200B ", body.getString("instructions"))
        assertEquals("DELETE", requests.delete().method)
        assertEquals("text", decodeProjectInstructions("""{"project_id":"p","instructions":"text"}"""))
        assertEquals("", decodeProjectInstructions("""{"project_id":"p","instructions":""}"""))
    }

    @Test fun `prompt text is normalized the way the server stores it`() {
        assertEquals("a\nb\n\nc", sanitizePrompt("\n a \r\nb\t\r\n\n\n\nc\u00A0\u0085".replaceFirst(" a", "a")))
        assertEquals("abc", sanitizePrompt("a\u200Bb\uFEFFc\u202E"))
        // ZWNJ and characters outside the BMP stay.
        assertEquals("a\u200Cb \uD83D\uDE00", sanitizePrompt("a\u200Cb \uD83D\uDE00"))
        assertEquals("", sanitizePrompt(" \u2003\u2060\n"))
    }

    @Test fun `a draft whose page gave way shows again until it is dropped`() = runBlocking {
        val drafts = ProjectInstructionsDrafts()
        val model = model(Source()).apply { load() }
        drafts.keep("p", drafts.open(model).apply { edit("Typed") })
        // The page reads the project again, where someone else saved meanwhile.
        val later = model(Source("Newer")).apply { load() }
        val editor = drafts.open(later)
        assertEquals("Typed", editor.draft)
        assertTrue(editor.conflict)
        assertEquals("Saved", drafts.open(ProjectInstructionsModel(Source(), project.copy(id = "other")).apply { load() }).draft)
        editor.loadLatest()
        drafts.keep("p", editor)
        assertEquals("Newer", drafts.open(later).draft)
    }

    @Test fun `only a visible change can be saved`() = runBlocking {
        val source = Source()
        val model = model(source)
        model.load()
        val editor = ProjectInstructionsEditor(model)
        assertFalse(editor.dirty)
        editor.edit("Saved \u200B\n")
        assertFalse(editor.canSave)
        editor.edit(" ")
        assertTrue(editor.dirty)
        assertFalse(editor.canSave)
        editor.edit("New \n")
        assertTrue(editor.save())
        assertEquals("New", model.saved)
    }

    @Test fun `a failed write keeps the draft and typing clears its error`() = runBlocking {
        val source = Source()
        val model = model(source)
        model.load()
        val editor = ProjectInstructionsEditor(model)
        source.failure = IOException("offline")
        assertFalse(editor.delete())
        assertTrue(editor.deleteError is IOException)
        editor.edit("New")
        assertNull(editor.deleteError)
        assertFalse(editor.save())
        assertTrue(editor.saveError is IOException)
        assertEquals("New", editor.draft)
        assertFalse(editor.busy)
        source.failure = null
        assertTrue(editor.save())
        assertTrue(ProjectInstructionsEditor(model).delete())
        assertEquals("", model.saved)
    }

    @Test fun `someone else's change blocks saving until it is resolved`() = runBlocking {
        val source = Source()
        val model = model(source)
        model.load()
        val editor = ProjectInstructionsEditor(model)
        editor.edit("Mine")
        source.saved = "Theirs"
        model.load()
        assertTrue(editor.conflict)
        assertFalse(editor.canSave)
        assertFalse(editor.canDelete)
        editor.keepDraft()
        assertFalse(editor.conflict)
        assertEquals("Mine", editor.draft)
        assertTrue(editor.canSave)
        source.saved = "Theirs again"
        model.load()
        editor.loadLatest()
        assertEquals("Theirs again", editor.draft)
        assertFalse(editor.dirty)
        assertFalse(editor.conflict)
    }

    @Test fun `a restored draft waits for the saved text and compares with it`() = runBlocking {
        val source = Source()
        val model = model(source)
        model.load()
        val editor = ProjectInstructionsEditor(model)
        editor.edit("Mine")
        fun restore(): Pair<ProjectInstructionsModel, ProjectInstructionsEditor> {
            val fresh = model(source)
            val saver = ProjectInstructionsEditor.saver(fresh)
            val state = with(saver) { SaverScope { true }.save(editor) }
            return fresh to requireNotNull(saver.restore(requireNotNull(state)))
        }
        val (fresh, restored) = restore()
        assertEquals("Mine", restored.draft)
        assertFalse(restored.canSave)
        fresh.load()
        assertTrue(restored.canSave)
        // The save landed before the process died: there is nothing to resolve.
        source.saved = "Mine"
        val (later, settled) = restore()
        later.load()
        assertFalse(settled.conflict)
        assertFalse(settled.dirty)
    }

    @Test fun `an answer from before a save does not replace the saved text`() = runBlocking {
        val source = Source()
        val model = model(source)
        model.load()
        val gate = CompletableDeferred<Unit>()
        source.gate = gate
        val refresh = launch(start = CoroutineStart.UNDISPATCHED) { model.load() }
        val editor = ProjectInstructionsEditor(model)
        editor.edit("New")
        assertTrue(editor.save())
        gate.complete(Unit)
        refresh.join()
        assertEquals("New", model.saved)
    }

    @Test fun `a first failed load can be retried and an expired session is not a failure`() {
        val source = Source()
        val model = ProjectInstructionsModel(source, project)
        source.failure = IOException("offline")
        runBlocking { model.load() }
        assertTrue(model.failed)
        source.failure = null
        runBlocking { model.load() }
        assertFalse(model.failed)
        source.failure = IOException("offline")
        runBlocking { model.load() }
        assertEquals("Saved", model.saved)
        assertFalse(model.failed)
        source.failure = SessionExpired()
        assertThrows(SessionExpired::class.java) { runBlocking { model.load() } }
        assertFalse(model.failed)
    }
}
