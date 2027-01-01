package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatStatus
import java.io.IOException
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ComposerTest {
    private val model = ChatModel("id", "model", "p", "provider", listOf("low", "high"), "low")
    private val draft = ComposerDraft("line 1\nline 2")
    private val settings = ChatSettings.decode(JSONObject("""{"owner_id":"owner","owner_username":"user","organization_id":"org",
        "last_model_config_id":"id","last_reasoning_effort":"high","mcp_server_ids":[]}"""))
    private val record = ChatRecord("title", ChatStatus.Waiting, false, null, null, settings, owned = true)
    private val history = ConversationState("c", emptyList(), emptyList(), false, 8)
    private val composer = Composer(draft, ModelCatalog(listOf(model), null, false), mcp = McpServers(defaults = listOf("default")), connected = true)
    private val view = ConversationView(history, record, composer = composer)
    private val requests = ConversationRequests("https://coder.example.com".toHttpUrl(), "c")

    @Test fun `prompt cycling is available during streaming but not pending writes edits or read only visits`() {
        val loaded = view.copy(prompts = listOf("Earlier"))
        assertEquals(loaded.prompts, loaded.promptHistory)
        assertEquals(loaded.prompts, loaded.copy(record = record.copy(status = ChatStatus.Running)).promptHistory)
        assertNull(loaded.copy(record = record.copy(archived = true)).promptHistory)
        assertNull(loaded.copy(record = record.copy(owned = false)).promptHistory)
        assertNull(loaded.copy(composer = composer.copy(pending = Submission.Send)).promptHistory)
        for (kind in EditKind.entries) {
            val edit = ComposerEdit(kind, 7, draft, draft)
            assertNull(loaded.copy(composer = composer.copy(editing = edit)).promptHistory)
        }
    }

    @Test fun `permission missing model offline empty and pending sends all suppress submit`() {
        assertTrue(view.canSend)
        for (other in listOf(view.copy(record = record.copy(archived = true)), view.copy(record = record.copy(owned = false)),
            view.copy(composer = composer.copy(catalog = null)), view.copy(composer = composer.copy(connected = false)),
            view.copy(composer = composer.copy(draft = ComposerDraft(" \n"))), view.copy(composer = composer.copy(pending = Submission.Send)))) {
            assertFalse(other.canSend)
        }
        assertEquals("@user", settings.ownerLabel)
        assertEquals("Name", ChatSettings.decode(JSONObject("""{"owner_name":" Name ","owner_username":"user"}""")).ownerLabel)
    }

    @Test fun `failed send restores previous and subsequent typing and rolls back only its own preview`() {
        val submission = SubmissionRequest(Submission.Send, view, false)
        val shown = submission.begin()
        assertEquals("", shown.composer.draft.text)
        assertEquals(draft, shown.composer.sendingDraft)
        assertTrue(shown.editable)
        assertTrue(shown.history!!.shownMessages.single().id.isPendingId())
        val incoming = shown.history.frame("""[{"type":"message","message":{"role":"assistant","id":7}}]""")
        val live = shown.copy(composer = shown.composer.copy(draft = ComposerDraft("next")), history = incoming)
        val result = submission.finish(live, HttpFailure(403, "Denied", "Policy"))
        assertEquals("line 1\nline 2\n\nnext", result.composer.draft.text)
        assertEquals(listOf(7L), result.history!!.shownMessages.map { it.id })
        assertNull(result.composer.sendingDraft)
        assertEquals("Denied", result.composer.error?.message)
        assertTrue(result.canSend)
        assertEquals("next", submission.finish(live).composer.draft.text)
    }

    @Test fun `a send that never arrives keeps later typing and brings a notice without sending again`() {
        val submission = SubmissionRequest(Submission.Send, view, false)
        val typing = submission.begin().let { it.copy(composer = it.composer.copy(draft = ComposerDraft("next"))) }
        val accepted = submission.finish(typing, reply = """{"queued":false,"message":{"id":7}}""", now = 0)
        val queue = """[{"type":"queue_update","snapshot_version":${accepted.history!!.version + 1},"queued_messages":[]}]"""
        val lost = accepted.copy(history = accepted.history.frame(queue, unconfirmedSendDelay))
        assertTrue(lost.history!!.shownMessages.isEmpty())
        assertTrue(lost.history.pending.lostSend)
        assertEquals("next", lost.composer.draft.text)
        assertNull(lost.composer.error)
        assertNull(lost.composer.pending)
    }

    @Test fun `empty saved MCP selection beats organization defaults and model effort comes from chat`() {
        fun body(before: ConversationView): JSONObject {
            val buffer = Buffer()
            SubmissionRequest(Submission.Send, before, false).request(requests).body!!.writeTo(buffer)
            return JSONObject(buffer.readUtf8())
        }
        assertEquals(0, body(view).getJSONArray("mcp_server_ids").length())
        val picked = view.copy(composer = composer.copy(pickedMcp = listOf("chosen")))
        assertEquals(listOf("chosen"), body(picked).getJSONArray("mcp_server_ids").strings())
        assertEquals("high", body(view).getString("reasoning_effort"))
        val fresh = view.copy(record = record.copy(settings = settings.copy(mcp = null)))
        assertEquals("default", body(fresh).getJSONArray("mcp_server_ids").getString(0))
    }

    @Test fun `binding is owner only same organization and stale retries never change a different workspace`() {
        val target = ChatWorkspace("one", "first", "org")
        val change = WorkspaceChange(null, target)
        assertTrue(view.accepts(change))
        assertFalse(view.accepts(WorkspaceChange(null, null)))
        assertFalse(view.accepts(change.copy(target = target.copy(organization = "other"))))
        assertFalse(view.copy(record = record.copy(archived = true)).accepts(change))
        assertFalse(view.copy(record = record.copy(owned = false)).accepts(change))
        assertFalse(view.copy(composer = composer.copy(draft = draft.copy(files = listOf(DraftFile(TestFile("text/plain")))))).accepts(change))
        val submission = SubmissionRequest(change, view, false)
        val patch = submission.request(requests)
        assertEquals("PATCH", patch.method)
        assertEquals(requests.chat, patch.url)
        patch.assertBody("""{"workspace_id":"one"}""")
        val pending = submission.begin()
        assertFalse(pending.editable)
        assertEquals("first", pending.workspaceName)
        assertFalse(pending.workspaceConnected)
        val bound = submission.finish(pending)
        assertFalse(bound.accepts(change))
        assertEquals(listOf(target), bound.workspaceChoices())
        assertEquals(listOf(target), bound.copy(workspaces = listOf(target)).workspaceChoices())
    }

    @Test fun `draft attachment controls require a resolved catalog and an idle owner composer`() {
        val empty = composer.copy(catalog = ModelCatalog(emptyList(), null, false))
        val ready = view.copy(composer = empty)
        assertTrue(ready.canAttach)
        assertFalse(ready.canSend)
        assertFalse(ready.copy(record = record.copy(owned = false)).canAttach)
        assertFalse(ready.copy(record = record.copy(archived = true)).canAttach)
        assertFalse(view.copy(composer = empty.copy(catalog = null)).canAttach)
        val submitting = view.copy(composer = composer.copy(pending = Submission.Send))
        assertTrue(submitting.canDraft)
        assertFalse(submitting.canAttach)
    }

    @Test fun `drafting is independent of the catalog and still requires an active owner`() {
        val noCatalog = view.copy(composer = composer.copy(catalog = null))
        assertTrue(noCatalog.canDraft)
        assertFalse(noCatalog.canAttach)
        assertFalse(noCatalog.editable)
        assertFalse(noCatalog.canSend)
        assertTrue(view.canDraft)
        assertTrue(view.canAttach)
        assertTrue(view.editable)
        assertFalse(view.copy(record = record.copy(archived = true)).canDraft)
        assertFalse(view.copy(record = record.copy(owned = false)).canDraft)
    }

    @Test fun `binding survives a missing model while sends stay gated`() {
        val noModel = view.copy(composer = composer.copy(catalog = null))
        assertFalse(noModel.editable)
        assertFalse(noModel.canSend)
        val target = ChatWorkspace("one", "first", "org")
        val bind = WorkspaceChange(null, target)
        val detach = WorkspaceChange("one", null)
        assertTrue(noModel.accepts(bind))
        val submission = SubmissionRequest(bind, noModel, false)
        val pending = submission.begin()
        assertFalse(pending.accepts(detach))
        val bound = submission.finish(pending)
        assertTrue(bound.accepts(detach))
        assertFalse(bound.canSend)
        for (blocked in listOf(
            noModel.copy(composer = noModel.composer.copy(pending = Submission.Send)),
            noModel.copy(composer = noModel.composer.copy(connected = false)),
            noModel.copy(composer = noModel.composer.copy(editing = ComposerEdit(EditKind.History, 7, draft, draft))),
            noModel.copy(history = null),
            noModel.copy(record = record.copy(settings = null)),
            noModel.copy(record = record.copy(settings = settings.copy(organization = ""))),
        )) {
            assertFalse(blocked.accepts(bind))
        }
    }

    @Test fun `detach parks workspace uploads only and rollback keeps simultaneous title and archive updates`() {
        val zip = DraftFile(TestFile("application/zip"), result = UploadedFile.Workspace("/a", "a", 1, "application/zip", "one"))
        val text = DraftFile(TestFile("text/plain"), result = UploadedFile.Chat("b"))
        val bound = view.copy(composer = composer.copy(draft = draft.copy(files = listOf(zip, text))),
            record = record.copy(workspaceId = "one", agent = "a", buildId = "build"), workspace = BoundWorkspace("first", connectedRoot = true))
        val change = WorkspaceChange("one", null)
        assertTrue(bound.accepts(change))
        val submission = SubmissionRequest(change, bound, false)
        submission.request(requests).assertBody("""{"workspace_id":"00000000-0000-0000-0000-000000000000"}""")
        val pending = submission.begin()
        assertNull(pending.record!!.workspaceId)
        assertNull(pending.record.agent)
        assertNull(pending.record.buildId)
        assertEquals(listOf(text), pending.composer.draft.files)
        assertEquals(listOf(zip), pending.composer.draft.parked)
        val success = submission.finish(pending)
        assertTrue(success.canSend)
        assertEquals(listOf(text), success.composer.draft.forWorkspace("two").files)
        assertEquals(listOf(text, zip), success.composer.draft.forWorkspace("one").files)
        val failed = submission.finish(pending.copy(record = pending.record.copy(title = "changed", archived = true)), IOException())
        assertEquals(bound.record!!.copy(title = "changed", archived = true), failed.record)
        assertEquals(bound.workspaceName, failed.workspaceName)
        assertTrue(failed.workspaceConnected)
        assertEquals(bound.composer.draft, failed.composer.draft)
        assertFalse(failed.accepts(change))
    }

    @Test fun `stop is exclusive and never clears the editor while plan rolls back on failure`() {
        for (status in listOf(ChatStatus.Running, ChatStatus.RequiresAction)) {
            val running = view.copy(history = history.copy(status = status))
            assertTrue(running.canInterrupt)
            val stop = SubmissionRequest(Submission.Interrupt, running, false)
            val pending = stop.begin()
            assertFalse(pending.canInterrupt)
            assertFalse(pending.canSend)
            val stopped = stop.finish(pending)
            assertEquals(draft, stopped.composer.draft)
            if (status == ChatStatus.Running) {
                assertFalse(stopped.canInterrupt)
                assertFalse(stopped.canSend)
                assertEquals(ComposerAction.Stop, draft.actionSlot(true, null, false, false, true, stopped.interrupting))
                assertTrue(stop.finish(pending, IOException()).canInterrupt)
            }
        }
        assertFalse(view.copy(history = history.copy(status = ChatStatus.Interrupting)).canInterrupt)
        val plan = SubmissionRequest(Submission.Plan, view, false)
        val pending = plan.begin()
        assertFalse(pending.editable)
        assertTrue(pending.record!!.settings!!.planning)
        assertFalse(plan.finish(pending, IOException()).record!!.settings!!.planning)
        assertNull(plan.finish(pending).composer.error)
    }

    @Test fun `files block submission until ready and restore after failure without affecting tool replies`() {
        val file = DraftFile(TestFile("text/plain"))
        val attached = file.copy(result = UploadedFile.Chat("one"))
        val ready = ComposerDraft(files = listOf(attached))
        fun withDraft(draft: ComposerDraft) = view.copy(composer = composer.copy(draft = draft))
        assertFalse(withDraft(draft.copy(files = listOf(file))).canSend)
        assertFalse(withDraft(ready.copy(files = listOf(file.copy(issue = UploadIssue.Failed())))).canSend)
        assertTrue(withDraft(ready).canSend)
        val send = SubmissionRequest(Submission.Send, withDraft(ready), false)
        val pending = send.begin()
        assertTrue(pending.composer.draft.empty)
        assertEquals(ready, send.finish(pending, IOException()).composer.draft)
        val typing = pending.copy(composer = pending.composer.copy(draft = ComposerDraft("new")))
        assertEquals(ready.copy(text = "new"), send.finish(typing, IOException()).composer.draft)
        assertEquals(ready, ready.interruptedUploads())
        assertEquals(UploadIssue.Failed(), draft.copy(files = listOf(file)).interruptedUploads().files.single().issue)
        val failed = file.copy(issue = UploadIssue.Failed())
        val sent = file.copy(result = UploadedFile.Chat("sent"))
        assertEquals(listOf(failed, sent.copy(source = null)), draft.copy(files = listOf(failed, sent)).parked().files)
        val reply = SubmissionRequest(ToolReply("reply", "answer"), withDraft(ready), false)
        assertEquals(ready, reply.begin().composer.draft)
        reply.request(requests).assertBody("""{"content":[{"type":"text","text":"answer"}],"model_config_id":"id",
            "reasoning_effort":"high","mcp_server_ids":[]}""")
        val remote = UploadedFile.Workspace("/f", "f", 1L, "text/html", "w")
        val bound = withDraft(draft.copy(files = listOf(file.copy(result = remote))))
        assertFalse(bound.canSend)
        assertTrue(bound.copy(record = record.copy(workspaceId = "w")).canSend)
    }

    @Test fun `whole text built ins await all sources and never queue an optimistic message`() {
        val catalog = Skills(SkillScope("org"), emptyList(), emptySet())
        for (command in ChatCommand.entries) {
            val prompt = ComposerDraft("  ${command.trigger} ")
            val pending = view.copy(composer = composer.copy(draft = prompt))
            assertNull(pending.sendAction())
            assertNull(pending.copy(skills = catalog.copy(failed = setOf(SkillSource.Project))).sendAction())
            val shadow = Skill(SkillSource.Personal, command.trigger.drop(1), "description")
            assertEquals(Submission.Send, pending.copy(skills = catalog.copy(stored = listOf(shadow))).sendAction())
            val ready = pending.copy(skills = catalog)
            assertEquals(command, ready.sendAction())
            val submit = SubmissionRequest(command, ready, afterTurn = true)
            val request = submit.request(requests)
            assertEquals("/api/v2/chats/c${command.trigger}", request.url.encodedPath)
            assertEquals("POST", request.method)
            assertEquals(0L, request.body!!.contentLength())
            val started = submit.begin()
            assertTrue(started.composer.draft.empty)
            assertEquals(ready.history, started.history)
            assertTrue(submit.finish(started).composer.draft.empty)
            assertEquals(prompt, submit.finish(started, HttpFailure(403)).composer.draft)
            val file = DraftFile(TestFile("text/plain"), result = UploadedFile.Chat("f"))
            val attached = ready.copy(composer = composer.copy(draft = prompt.copy(files = listOf(file))))
            assertEquals(Submission.Send, attached.sendAction())
            assertEquals(Submission.Send, ready.copy(composer = composer.copy(draft = prompt.changed("${command.trigger} text"))).sendAction())
        }
    }

    @Test fun `a command from the context popup leaves the draft and waits for the turn`() {
        for (command in ChatCommand.entries) {
            val action = ContextAction(command)
            assertTrue(view.accepts(action))
            val submit = SubmissionRequest(action, view, afterTurn = false)
            assertEquals("/api/v2/chats/c${command.trigger}", submit.request(requests).url.encodedPath)
            val started = submit.begin()
            assertEquals(draft, started.composer.draft)
            assertFalse(started.accepts(action))
            assertEquals(view, submit.finish(started))
            val refused = submit.finish(started, HttpFailure(409, "Busy"))
            assertEquals(draft, refused.composer.draft)
            assertEquals("Busy", refused.composer.error?.message)
            for (other in listOf(view.copy(record = record.copy(archived = true)), view.copy(record = record.copy(owned = false)),
                view.copy(composer = composer.copy(connected = false)), view.copy(record = record.copy(status = ChatStatus.Running)))) {
                assertFalse(other.accepts(action))
            }
        }
        val queued = view.copy(history = history.copy(queue = listOf(QueuedMessage(1, "queue", MessageContent(), false))))
        assertTrue(queued.accepts(ContextAction(ChatCommand.Compact)))
        assertFalse(queued.accepts(ContextAction(ChatCommand.Clear)))
    }

    @Test fun `pending line comment can send by itself and is restored with later notes after a rejection`() {
        val comment = LineComment(FileReference("api/service.kt", 15, 16, "    ready()\n"), "Use the clock")
        val pending = ComposerDraft(comments = listOf(comment))
        val current = view.copy(composer = composer.copy(draft = pending))
        assertFalse(pending.empty)
        assertEquals(Submission.Send, current.sendAction())
        assertNull(current.copy(composer = composer.copy(draft = pending.changed("/clear"))).commandCandidate)
        val send = SubmissionRequest(Submission.Send, current, false)
        val body = Buffer().also { send.request(requests).body!!.writeTo(it) }.readUtf8()
        val content = JSONObject(body).getJSONArray("content")
        assertEquals(2, content.length())
        val ref = content.getJSONObject(0)
        assertEquals(5, ref.length())
        assertEquals("file-reference", ref.getString("type"))
        assertEquals("api/service.kt", ref.getString("file_name"))
        assertEquals(15, ref.getInt("start_line"))
        assertEquals(16, ref.getInt("end_line"))
        assertEquals("    ready()\n", ref.getString("content"))
        assertEquals("Use the clock", content.getJSONObject(1).getString("text"))
        val sending = send.begin()
        assertTrue(sending.composer.draft.empty)
        val first = sending.history!!.shownMessages.single().content.blocks.first() as MessageBlock.Reference
        assertEquals("api/service.kt:L15-L16", first.label)
        val typed = sending.copy(composer = sending.composer.copy(draft = ComposerDraft("Next note")))
        val failed = send.finish(typed, HttpFailure(403))
        assertEquals(pending.changed("Next note"), failed.composer.draft)
        assertTrue(failed.history!!.shownMessages.isEmpty())
    }

    @Test fun `ordinary mid-turn sends specify steer or queue while idle sends omit busy behavior`() {
        for (status in listOf(ChatStatus.Running, ChatStatus.Interrupting, ChatStatus.Waiting)) for (after in listOf(false, true)) {
            val current = view.copy(record = record.copy(status = status))
            val request = SubmissionRequest(Submission.Send, current, after).request(requests)
            val buffer = Buffer()
            request.body!!.writeTo(buffer)
            val expected = if (after) "queue" else if (status == ChatStatus.Waiting) "" else "steer"
            assertEquals(expected, JSONObject(buffer.readUtf8()).optString("busy_behavior"))
        }
    }

    @Test fun `composer has one action across voice send work and edit states`() {
        val empty = ComposerDraft("  ")
        val upload = ComposerDraft(files = listOf(DraftFile(TestFile("image/png"))))
        val bools = listOf(false, true)
        for (content in listOf(empty, draft, upload)) for (working in bools) for (edit in listOf(null, EditKind.Queue, EditKind.History)) {
            for (voice in bools) {
                fun slot(sending: Boolean, recording: Boolean) = content.actionSlot(working, edit, sending, recording, voice)
                assertEquals(ComposerAction.AcceptVoice, slot(true, true))
                assertEquals(ComposerAction.AcceptVoice, slot(false, true))
                assertEquals(ComposerAction.Sending, slot(true, false))
                val stop = working && (edit == EditKind.History || content === empty)
                val mic = voice && edit == null && !working && content === empty
                assertEquals(if (stop) ComposerAction.Stop else if (mic) ComposerAction.Mic else ComposerAction.Send, slot(false, false))
            }
        }
    }
}
