package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatStatus
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QueueEditingTest {
    private val row = QueuedMessage(5, "queue", TurnInput("original").content().content(), false, "demo", ComposerDraft("original"))
    private val settings = ChatSettings.decode(JSONObject("""{"owner_id":"owner","organization_id":"org"}"""))
    private val record = ChatRecord("title", ChatStatus.Waiting, false, null, null, settings, owned = true)
    private val model = ChatModel("demo", "Name", "p", "Provider", listOf("low", "high"), "low")
    private val history = ConversationState("c", emptyList(), listOf(row), false, 2)
    private val composer = Composer(catalog = ModelCatalog(listOf(model), null, false), connected = true,
        permission = QueuePermission.Allowed)
    private val view = ConversationView(history, record, composer = composer)
    private val begin = QueueChange.Edit(row.id, true)
    private val cancel = QueueChange.Edit(row.id, false)

    private fun ConversationView.apply(action: Submission): ConversationView {
        val request = SubmissionRequest(action, this, false)
        return request.finish(request.begin())
    }

    @Test fun `empty send promotes only confirmed authorized queue heads and refuses pending ids`() {
        assertEquals(QueueChange.Promote(5), view.sendAction())
        for (permission in listOf(QueuePermission.Checking, QueuePermission.Denied, QueuePermission.Failed)) {
            val restricted = view.copy(composer = composer.copy(permission = permission))
            assertFalse(restricted.accepts(QueueChange.Delete(5)))
            assertFalse(restricted.accepts(QueueChange.Promote(5)))
            assertTrue(restricted.accepts(begin))
            assertNull(restricted.sendAction())
        }
        val readonly = view.copy(record = record.copy(owned = false))
        assertFalse(readonly.accepts(begin))
        assertFalse(readonly.accepts(QueueChange.Delete(5)))
        for (item in listOf(row.copy(id = firstPendingId), row.copy(editing = true), row.copy(behavior = "steer"))) {
            val unpromotable = view.copy(history = history.copy(queue = listOf(item)))
            assertNull(unpromotable.sendAction())
        }
        assertFalse(view.copy(history = history.copy(queue = listOf(row.copy(draft = null)))).accepts(begin))
    }

    @Test fun `mixed queue edits retain exact in-place skills, server file IDs and workspace paths without uploading`() {
        val content = """[{"type":"text","text":"review "},{"type":"skill-invocation","skill_source":"org","skill_name":"design"},
            {"type":"text","text":" now"},{"type":"file","file_id":"report","media_type":"text/plain"},
            {"type":"workspace-file-reference","workspace_file_path":"/data/source.zip","workspace_file_name":"source.zip",
             "workspace_file_workspace_id":"work","workspace_file_size":11,"workspace_file_media_type":"application/zip"}]"""
        val queue = history.frame("""[{"type":"queue_update","snapshot_version":3,"queued_messages":[
            {"id":5,"busy_behavior":"queue","content":$content}]}]""")
        val mixed = view.copy(history = queue, record = record.copy(workspaceId = "work"))
        assertTrue(mixed.accepts(begin))
        val editor = mixed.apply(begin)
        val draft = editor.composer.draft
        assertEquals("review /org/design now", draft.text)
        assertEquals(2, draft.files.size)
        assertTrue(draft.files.none { it.uploading })
        assertFalse(editor.copy(record = record.copy(workspaceId = "other")).canSend)
        val changed = draft.changed("please " + draft.text)
        val save = editor.copy(composer = editor.composer.copy(draft = changed)).sendAction() as QueueChange.Edit
        val parts = save.input!!.content()
        assertEquals("please review ", parts.getJSONObject(0).getString("text"))
        assertEquals("design", parts.getJSONObject(1).getString("skill_name"))
        assertEquals(" now", parts.getJSONObject(2).getString("text"))
        assertEquals("report", parts.getJSONObject(3).getString("file_id"))
        assertEquals("/data/source.zip", parts.getJSONObject(4).getString("workspace_file_path"))
        assertEquals("work", parts.getJSONObject(4).getString("workspace_file_workspace_id"))
        assertEquals(listOf(UploadedFile.Chat("report")), changed.replace(changed.files.last(), null).uploaded)
        assertEquals(composer.draft, editor.apply(cancel).composer.draft)
        assertNull(editor.copy(history = history).followQueue().composer.editing)
    }

    @Test fun `unsupported or incomplete references prevent a lossy edit`() {
        for (part in listOf("""{"type":"file","data":"aA=="}""", """{"type":"future"}""",
            """{"type":"workspace-file-reference"}""", """{"type":"skill-invocation","skill_source":"new"}""")) {
            assertNull(JSONArray("""[{"type":"text","text":"preserve"},$part]""").editableDraft())
        }
    }

    @Test fun `edit saves only changed overrides while cancel restores previous multiline draft`() {
        val draft = ComposerDraft("first\nsecond")
        val editing = view.copy(composer = composer.copy(draft = draft)).apply(begin)
        assertEquals("original", editing.composer.draft.text)
        assertTrue(editing.history!!.shownQueue.single().editing)
        assertEquals(QueueChange.Edit(5, false, TurnInput("original")), editing.sendAction())
        val modified = editing.copy(composer = editing.composer.copy(draft = ComposerDraft("updated", "demo", "high"),
            editing = editing.composer.editing!!.copy(changedModel = true, changedEffort = true)))
        val action = QueueChange.Edit(5, false, TurnInput("updated", "demo", "high"))
        assertEquals(action, modified.sendAction())
        val saved = modified.apply(action)
        assertEquals(draft, saved.composer.draft)
        assertFalse(saved.history!!.shownQueue.single().editing)
        assertEquals(draft, modified.apply(cancel).composer.draft)
    }

    @Test fun `begin refusals preserve draft and failed saves keep both edits and newer typing`() {
        val prior = view.copy(composer = composer.copy(draft = ComposerDraft("before")))
        val start = SubmissionRequest(begin, prior, false)
        val denied = start.finish(start.begin(), HttpFailure(403))
        assertEquals(prior.composer.draft, denied.composer.draft)
        assertFalse(denied.history!!.shownQueue.single().editing)
        val editing = prior.apply(begin)
        val save = SubmissionRequest(editing.sendAction()!!, editing, false)
        val saving = save.begin()
        val failed = save.finish(saving.copy(composer = saving.composer.copy(draft = ComposerDraft("next"))), HttpFailure(503))
        assertEquals("original", failed.composer.draft.text)
        assertEquals("next", failed.apply(cancel).composer.draft.text)
        val remove = SubmissionRequest(QueueChange.Delete(5), prior, false)
        val missing = remove.finish(remove.begin(), HttpFailure(404))
        assertNull(missing.composer.error)
        assertTrue(missing.history!!.shownQueue.isEmpty())
        assertEquals(listOf(row), remove.finish(remove.begin(), HttpFailure(403)).history!!.shownQueue)
    }

    @Test fun `remote editing respects existing user input and pauses other edits until finished`() {
        val updated = history.copy(status = ChatStatus.Paused, queue = listOf(row.copy(editing = true), row.copy(id = 7)))
        val remote = view.copy(history = updated).followQueue()
        assertEquals(5L, remote.composer.editing?.id)
        assertFalse(remote.accepts(QueueChange.Edit(7, true)))
        assertTrue(remote.accepts(cancel))
        assertNull(remote.copy(history = history).followQueue().composer.editing)
        val typing = composer.copy(draft = ComposerDraft("typing"))
        assertEquals(typing, view.copy(history = updated, composer = typing).followQueue().composer)
        val changed = remote.copy(history = history, composer = remote.composer.copy(draft = typing.draft)).followQueue()
        assertEquals(typing.draft, changed.composer.draft)
        assertNull(changed.composer.editing)
    }

    @Test fun `queued edits keep file references between skill and text parts without turning them into uploads`() {
        val content = """[{"type":"text","text":"see "},{"type":"file-reference","file_name":"file.kt",
            "start_line":4,"end_line":4,"content":"val a = 4"},{"type":"skill-invocation","skill_source":"org","skill_name":"test"},
            {"type":"file-reference","file_name":"abc.kt","start_line":10,"end_line":11},{"type":"text","text":" check"}]"""
        val queue = history.frame("""[{"type":"queue_update","snapshot_version":3,"queued_messages":[
            {"id":5,"busy_behavior":"queue","content":$content}]}]""")
        val current = view.copy(history = queue)
        val editor = current.apply(begin)
        val draft = editor.composer.draft
        assertEquals("see /org/test check", draft.text)
        assertEquals(listOf("file.kt:L4", "abc.kt:L10-L11"), draft.comments.map { it.reference.title })
        val changed = draft.changed("please " + draft.text)
        val save = editor.copy(composer = editor.composer.copy(draft = changed)).sendAction() as QueueChange.Edit
        val parts = save.input!!.content()
        assertEquals(5, parts.length())
        assertEquals("please see ", parts.getJSONObject(0).getString("text"))
        assertEquals("val a = 4", parts.getJSONObject(1).getString("content"))
        assertEquals("test", parts.getJSONObject(2).getString("skill_name"))
        assertEquals("abc.kt", parts.getJSONObject(3).getString("file_name"))
        assertEquals("", parts.getJSONObject(3).getString("content"))
        assertEquals(" check", parts.getJSONObject(4).getString("text"))
        assertEquals(composer.draft, editor.apply(cancel).composer.draft)
        assertNull(JSONArray("""[{"type":"file-reference","file_name":"bad","start_line":3,"end_line":1}]""").editableDraft())
    }
}
