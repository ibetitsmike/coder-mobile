package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import com.coder.agents.wire.nilUuid
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HistoryEditingTest {
    private fun message(parts: String, role: String = "user", id: Long = 5) = ConversationState.seed("c", JSONObject(
        """{"messages":[{"id":$id,"role":"$role","model_config_id":"original","content":[$parts]}]}""",
    )).messages.single()

    @Test fun `stored user content restores leading whitespace and chip positions with existing upload ids`() {
        val row = message("""{"type":"text","text":"  "},{"type":"text","text":"review "},
            {"type":"skill-invocation","skill_source":"org","skill_name":"design"},
            {"type":"text","text":" now"},{"type":"file","file_id":"report","name":" report.txt ","media_type":"text/plain"},
            {"type":"workspace-file-reference","workspace_file_path":"/data/source.zip","workspace_file_name":"source.zip",
             "workspace_file_workspace_id":"work","workspace_file_size":11,"workspace_file_media_type":"application/zip"}""")
        assertEquals("original", row.model)
        val draft = requireNotNull(row.draft)
        assertEquals("  review /org/design now", draft.text)
        assertEquals(SkillInvocation(9, "/org/design", SkillSource.Organization, "design"), draft.skills.single())
        assertEquals(listOf(UploadedFile.Chat("report"), UploadedFile.Workspace("/data/source.zip", "source.zip", 11,
            "application/zip", "work")), draft.uploaded)
        assertTrue(draft.files.none { it.uploading })
        assertEquals("report.txt", draft.files.first().info?.name)
        assertEquals("report.txt", row.content.blocks.filterIsInstance<MessageBlock.Reference>().first { it.type == "file" }.label)
    }

    @Test fun `only durable user rows have drafts and unsupported attachments do not become editable uploads`() {
        val text = """{"type":"text","text":"visible"}"""
        for (role in listOf("system", "assistant", "tool")) assertNull(message(text, role).draft)
        for (id in listOf(-1L, 0L, firstPendingId)) assertNull(message(text, id = id).draft)
        assertNull(message("""$text,{"type":"file","media_type":"image/png"}""").draft)
        assertNull(message("""$text,{"type":"unrecognized"}""").draft)
        val hidden = """{"type":"context-file"},{"type":"skill"},{"type":"hook-context"}"""
        val unknown = """{"type":"file","file_id":"raw","media_type":"application/octet-stream"}"""
        assertEquals(ComposerDraft("visible"), message("$hidden,$text,$unknown").draft)
        assertNull(message("$hidden,$unknown").draft)
    }

    private val row = message("""{"type":"text","text":"original prompt"}""")
    private val model = ChatModel("current", "Model", "p", "Provider", listOf("low", "high"), "low")
    private val catalog = ModelCatalog(listOf(model, model.copy(id = "original")), "current", false)
    private val prior = ComposerDraft("before editing", effort = "high")
    private val composer = Composer(draft = prior, catalog = catalog, connected = true)
    private val record = ChatRecord("title", ChatStatus.Waiting, false, null, null, ChatSettings.decode(JSONObject()), owned = true)
    private val history = ConversationState("c", listOf(row), emptyList(), false, 1)
    private val view = ConversationView(history, record, composer = composer)
    private val reset = """{"type":"history_reset","snapshot_version":2,"history_reset":{"from_message_id":5}}"""

    @Test fun `only the owner can start on an existing user turn outside a submission`() {
        for (denied in listOf(view.copy(record = record.copy(owned = false)), view.copy(record = record.copy(archived = true)),
            view.copy(composer = composer.copy(pending = Submission.Send)), view.copy(composer = composer.copy(catalog = null)),
            view.copy(history = history.copy(messages = emptyList())))) {
            assertEquals(denied, denied.beginHistory(5))
        }
        assertEquals(view, view.beginHistory(firstPendingId))
        val editing = view.beginHistory(5)
        assertEquals(5L, editing.composer.editing?.historyId)
        assertEquals("original prompt", editing.composer.draft.text)
        assertEquals(view, editing.cancelHistory())
        val blank = editing.copy(composer = editing.composer.copy(draft = ComposerDraft()))
        assertNull(blank.sendAction())
    }

    @Test fun `model override compares picker to the original while effort requires an explicit change`() {
        fun save(original: String?, pick: String? = null, dirty: Boolean = false): TurnInput {
            val editor = view.copy(history = history.copy(messages = listOf(row.copy(model = original)))).beginHistory(5)
            val next = editor.copy(composer = editor.composer.copy(
                draft = ComposerDraft("/clear", pick, "high"), editing = editor.composer.editing!!.copy(changedEffort = dirty)))
            assertNull(next.commandCandidate)
            return (next.sendAction() as EditMessage).input
        }
        for (original in listOf(null, "", nilUuid, "current")) assertEquals(TurnInput("/clear"), save(original))
        assertEquals(TurnInput("/clear", "current"), save("original"))
        assertEquals(TurnInput("/clear", "current"), save("retired"))
        assertEquals(TurnInput("/clear", effort = "high"), save("original", "original", true))
    }

    @Test fun `cancel after refusal restores the draft as typed while saving and success waits for the stream`() {
        val editor = view.beginHistory(5)
        val request = SubmissionRequest(editor.sendAction()!!, editor, true)
        val waiting = request.begin()
        assertEquals(prior, waiting.composer.draft)
        assertNull(waiting.composer.editing)
        val typed = prior.changed("new text")
        val updated = waiting.copy(composer = waiting.composer.copy(draft = typed))
        val refused = request.finish(updated, java.io.IOException())
        assertEquals(editor.composer.draft, refused.composer.draft)
        assertEquals(5L, refused.composer.editing?.historyId)
        assertEquals(history.messages, refused.history!!.shownMessages)
        val cancel = refused.cancelHistory()
        assertEquals(typed, cancel.composer.draft)
        assertNull(cancel.composer.error)
        val accepted = request.finish(updated)
        assertEquals(typed, accepted.composer.draft)
        assertEquals(firstPendingId, accepted.history!!.shownMessages.single().id)
        assertEquals(accepted, accepted.beginHistory(5))
        val echo = waiting.history!!.frame("""[$reset,{"type":"message","message":{"id":8,"role":"user"}}]""")
        val late = request.finish(updated.copy(history = echo), java.io.IOException())
        assertNull(late.composer.editing)
        assertNull(late.composer.error)
        assertEquals(typed, late.composer.draft)
    }

    @Test fun `queue updates with the same id never hijack the edit and stale history loses its save target`() {
        val editor = view.beginHistory(5)
        val queue = history.frame("""[{"type":"queue_update","queued_messages":[{"id":5,"busy_behavior":"queue",
            "editing_since":"time","content":[{"type":"text","text":"queued"}]}]}]""")
        val marked = editor.copy(history = queue).followQueue()
        assertEquals(editor.composer, marked.composer)
        assertEquals(editor.composer, marked.beginQueue(QueueChange.Delete(5)).composer)
        val queued = marked.cancelHistory()
        assertEquals(5L, queued.composer.editing?.queueId)
        assertEquals("queued", queued.composer.draft.text)
        val removed = editor.copy(history = history.frame("[$reset]"))
        assertNull(removed.sendAction())
        assertEquals(prior, removed.followQueue().composer.draft)
        val dirty = removed.copy(composer = removed.composer.copy(draft = ComposerDraft("keep this"))).followQueue()
        assertNull(dirty.composer.editing)
        assertEquals("keep this", dirty.composer.draft.text)
    }

    @Test fun `pending replacement displays original attachment metadata but never adds it to the wire`() {
        val attached = message("""{"type":"file","file_id":"report","media_type":"text/plain","name":"notes.txt"}""")
        val editor = view.copy(history = history.copy(messages = listOf(attached))).beginHistory(5)
        val action = editor.sendAction() as EditMessage
        val request = SubmissionRequest(action, editor, false)
        val parts = request.begin().history!!.shownMessages.single().content
        assertEquals("notes.txt", (parts.blocks.single() as MessageBlock.Reference).label)
        val file = action.input.content().getJSONObject(0)
        assertEquals(setOf("file_id", "type"), file.keys().asSequence().toSet())
    }

    @Test fun `only current workspace references are submitted and inline file chips retain their position`() {
        val mixed = message("""{"type":"text","text":"see "},{"type":"file-reference","file_name":"file.kt",
            "start_line":4,"end_line":4,"content":"val a = 4"},{"type":"text","text":" now"},
            {"type":"workspace-file-reference","workspace_file_path":"/src","workspace_file_name":"src",
             "workspace_file_workspace_id":"work","workspace_file_size":11,"workspace_file_media_type":"application/zip"}""")
        val current = view.copy(history = history.copy(messages = listOf(mixed)))
        val detached = current.beginHistory(5).sendAction() as EditMessage
        assertTrue(detached.input.files.isEmpty())
        assertEquals("file.kt", detached.input.content().getJSONObject(1).getString("file_name"))
        val attached = current.copy(record = record.copy(workspaceId = "work")).beginHistory(5)
        val save = attached.sendAction() as EditMessage
        assertEquals("work", (save.input.files.single() as UploadedFile.Workspace).workspace)
        assertNull(attached.copy(record = record.copy(workspaceId = "other")).sendAction())
    }
}
