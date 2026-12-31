package com.coder.agents.automations

import androidx.compose.runtime.snapshots.Snapshot
import com.coder.agents.auth.HttpFailure
import com.coder.agents.ui.automationCreateConfirmation
import com.coder.agents.wire.Organization
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AutomationEditorTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val organization = Organization("org", "Organization", true)
    private class Server {
        private val base = "/api/experimental/organizations/org/chats/automations"
        val requests = mutableListOf<Request>()
        var write: suspend (Request) -> String = { error("Unexpected write: ${it.url}") }
        var detailRow: JSONObject? = null
        var detailFailure: Exception? = null
        var listRows: List<JSONObject> = emptyList()
        var listFailure: Exception? = null

        fun createCount(): Int = requests.count {
            it.method == "POST" && it.url.encodedPath == base
        }

        suspend fun send(request: Request): String {
            requests += request
            val path = request.url.encodedPath
            if (path == "/api/v2/authcheck") return "{}"
            if (request.method == "GET" && path == base) {
                listFailure?.let { throw it }
                return JSONArray().apply { listRows.forEach(::put) }.toString()
            }
            if (request.method == "GET" && path.startsWith("$base/")) {
                detailFailure?.let { throw it }
                return detailRow?.toString() ?: throw HttpFailure(404)
            }
            return write(request)
        }
    }

    private fun row(
        id: String = "row",
        kind: String = "schedule",
        enabled: Boolean = true,
        name: String = "Automation",
        prompt: String = "Prompt",
        targetMode: String = "new_chat",
        model: String? = "model",
        project: String? = "project",
        chat: String? = "chat",
        cron: String? = "0 9 * * 1-5",
        zone: String? = "UTC",
    ) = JSONObject()
        .put("id", id).put("organization_id", organization.id).put("owner_id", "owner")
        .put("name", name).put("prompt", prompt).put("kind", kind).put("enabled", enabled)
        .put("target_mode", targetMode)
        .apply {
            if (model != null) put("new_chat_model_config_id", model)
            if (project != null) put("project_id", project)
            if (targetMode == "existing_chat") {
                put("target_chat_id", chat)
                put("target_chat", JSONObject().put("id", chat).put("title", "Chat").put("archived", false))
            }
            if (cron != null) put("schedule_cron", cron)
            if (zone != null) put("schedule_time_zone", zone)
        }

    private fun automation(row: JSONObject): Automation = requireNotNull(decodeAutomation(row))

    private fun feed(server: Server) = AutomationFeed(origin, send = server::send,
        organizations = { listOf(organization) })

    private suspend fun newEditor(server: Server, scope: CoroutineScope): Pair<AutomationEditor, AutomationFeed> {
        val feed = feed(server)
        feed.refresh()
        server.requests.clear()
        val editor = AutomationEditor(feed, server::send, scope, AutomationForm.new(organization.id, "UTC"))
        editor.form = editor.form.copy(organization = organization.id, name = "Name", prompt = "Prompt",
            model = "model", project = null, zone = "UTC")
        return editor to feed
    }

    private fun editEditor(server: Server, scope: CoroutineScope): AutomationEditor {
        val original = automation(requireNotNull(server.detailRow))
        return AutomationEditor(
            feed(server),
            server::send,
            scope,
            AutomationForm.of(original),
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
    }

    private fun body(request: Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    @Test fun `create saves once and refreshes the list`() = runTest {
        val server = Server()
        server.write = { request ->
            assertEquals("POST", request.method)
            val created = row(id = "new", name = "Name", prompt = "Prompt", project = null)
            server.listRows = listOf(created)
            created.toString()
        }
        val (editor, feed) = newEditor(server, backgroundScope)
        editor.save()
        editor.save()
        runCurrent()
        assertEquals(1, server.createCount())
        assertTrue(editor.result is SaveResult.Saved)
        assertFalse(editor.saving)
        assertEquals(listOf("new"), feed.rows.map { it.id })
        assertFalse(editor.changed)
    }

    @Test fun `an edit sends only the name`() = runTest {
        val server = Server()
        server.detailRow = row(name = "Old")
        server.write = { request ->
            assertEquals("PATCH", request.method)
            row(name = "New").toString()
        }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "  New  ")
        editor.save()
        runCurrent()
        assertEquals(1, server.requests.size)
        assertEquals("PATCH", server.requests.single().method)
        assertEquals("{\"name\":\"New\"}", body(server.requests.single()))
        assertTrue(editor.result is SaveResult.Saved)
        assertFalse(editor.changed)
    }

    @Test fun `a target project change sends the whole target`() = runTest {
        val server = Server()
        server.detailRow = row(project = "old")
        server.write = { row(project = "new").toString() }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(project = "new")
        editor.save()
        runCurrent()
        val sent = JSONObject(body(server.requests.single()))
        assertEquals(setOf("target_mode", "new_chat_model_config_id", "project_id"),
            sent.keys().asSequence().toSet())
        assertEquals("new", sent.getString("project_id"))
        assertEquals("model", sent.getString("new_chat_model_config_id"))
    }

    @Test fun `an event edit sends only name and prompt`() = runTest {
        val server = Server()
        server.detailRow = row(kind = "mcp_event", targetMode = "existing_chat", model = null,
            project = null, cron = null, zone = null)
        server.write = { row(kind = "mcp_event", targetMode = "existing_chat", name = "New", model = null,
            project = null, cron = null, zone = null).toString() }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(setOf("name"), JSONObject(body(server.requests.single())).keys().asSequence().toSet())
    }

    @Test fun `another project clears only the project's error`() = runTest {
        val server = Server()
        server.detailRow = row(project = "old")
        server.write = {
            throw HttpFailure(400, "Bad", null, validations = 2, fields = mapOf("project_id" to "not yours", "name" to "bad name"))
        }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New", project = "new")
        editor.save()
        runCurrent()
        assertEquals(setOf(FormField.Project, FormField.Name), editor.fieldErrors.keys)
        editor.form = editor.form.copy(project = null)
        assertEquals(setOf(FormField.Name), editor.fieldErrors.keys)
    }

    @Test fun `field validations and other details are separated`() = runTest {
        val server = Server()
        server.detailRow = row()
        server.write = {
            throw HttpFailure(400, "Bad", "Detail", validations = 2,
                fields = mapOf("name" to "bad name", "other" to "other detail"))
        }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(mapOf(FormField.Name to "bad name"), editor.fieldErrors)
        assertEquals(SaveResult.NotSaved("Bad", "other detail"), editor.result)
        assertEquals(listOf("PATCH"), server.requests.map { it.method })
        editor.form = editor.form.copy(name = "Newer")
        assertTrue(editor.fieldErrors.isEmpty())
    }

    @Test fun `an old server edit validation reports cannot edit`() = runTest {
        val server = Server()
        server.detailRow = row()
        server.write = {
            throw HttpFailure(400, "Bad", "Detail", validations = 1,
                fields = mapOf("enabled" to "Validation failed for tag required"))
        }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(SaveResult.CannotEdit, editor.result)
        assertTrue(editor.fieldErrors.isEmpty())
        assertEquals("New", editor.form.name)
        assertTrue(editor.changed)
        val sent = JSONObject(body(server.requests.single()))
        assertEquals("New", sent.getString("name"))
        assertFalse(sent.has("enabled"))
    }

    @Test fun `a create with an enabled validation keeps the existing result`() = runTest {
        val server = Server()
        server.write = {
            throw HttpFailure(400, "Bad", "Detail", validations = 1,
                fields = mapOf("enabled" to "Validation failed for tag required"))
        }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.NotSaved("Bad", "Validation failed for tag required"), editor.result)
        assertTrue(editor.fieldErrors.isEmpty())
    }

    @Test fun `a conflict is not saved and the edit is reread`() = runTest {
        val server = Server()
        server.detailRow = row()
        server.write = { throw HttpFailure(409, "conflict", "changed") }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(SaveResult.NotSaved("conflict", "changed"), editor.result)
        assertEquals(listOf("PATCH", "GET"), server.requests.map { it.method })
    }

    @Test fun `a lost create may exist and another save is manual`() = runTest {
        val server = Server()
        server.write = { throw IOException("offline") }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertEquals(1, server.createCount())
        server.write = { row(id = "new", name = "Name", prompt = "Prompt", project = null).toString() }
        editor.save()
        runCurrent()
        assertEquals(2, server.createCount())
        assertTrue(editor.result is SaveResult.Saved)
    }

    @Test fun `a lost edit read is lost`() = runTest {
        val server = Server()
        server.detailRow = row()
        server.detailFailure = IOException("offline")
        server.write = { throw HttpFailure(500) }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(SaveResult.Lost, editor.result)
        assertEquals(listOf("PATCH", "GET"), server.requests.map { it.method })
    }

    @Test fun `not found distinguishes gone unavailable and create unavailable`() = runTest {
        val goneServer = Server()
        goneServer.detailRow = row()
        goneServer.detailFailure = HttpFailure(404)
        goneServer.write = { throw HttpFailure(404) }
        val gone = editEditor(goneServer, backgroundScope)
        gone.form = gone.form.copy(name = "New")
        gone.save()
        runCurrent()
        assertEquals(SaveResult.Gone, gone.result)

        val unavailableServer = Server()
        unavailableServer.detailRow = row()
        unavailableServer.detailFailure = HttpFailure(404)
        unavailableServer.listFailure = HttpFailure(404)
        unavailableServer.write = { throw HttpFailure(404) }
        val unavailable = editEditor(unavailableServer, backgroundScope)
        unavailable.form = unavailable.form.copy(name = "New")
        unavailable.save()
        runCurrent()
        assertEquals(SaveResult.Unavailable, unavailable.result)

        val createServer = Server()
        createServer.write = { throw HttpFailure(404) }
        val (create, _) = newEditor(createServer, backgroundScope)
        create.save()
        runCurrent()
        assertEquals(SaveResult.Unavailable, create.result)
        assertEquals(1, createServer.createCount())
    }

    @Test fun `an uncertain edit can be confirmed or remain not saved`() = runTest {
        val confirmedServer = Server()
        confirmedServer.detailRow = row(name = "Old")
        confirmedServer.write = {
            confirmedServer.detailRow = row(name = "New", enabled = false)
            throw IOException("offline")
        }
        val confirmed = editEditor(confirmedServer, backgroundScope)
        confirmed.form = confirmed.form.copy(name = "New")
        confirmed.save()
        runCurrent()
        val saved = confirmed.result as SaveResult.Saved
        assertTrue(saved.paused)
        assertTrue(saved.missing.isEmpty())

        val missingServer = Server()
        missingServer.detailRow = row(name = "Old")
        missingServer.write = { throw HttpFailure(503) }
        val missing = editEditor(missingServer, backgroundScope)
        missing.form = missing.form.copy(name = "New")
        missing.save()
        runCurrent()
        assertEquals(SaveResult.NotYet, missing.result)
        assertTrue(missing.changed)
        missingServer.write = { row(name = "New").toString() }
        missing.save()
        runCurrent()
        assertEquals("{\"name\":\"New\"}", body(missingServer.requests.last { it.method == "PATCH" }))
        assertFalse(missing.changed)
    }

    @Test fun `a malformed create answer may exist without a second post`() = runTest {
        val server = Server()
        server.write = { "not json" }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertEquals(1, server.createCount())
    }

    @Test fun `a saving editor cannot send twice`() = runTest {
        val server = Server()
        val gate = CompletableDeferred<Unit>()
        server.write = { request ->
            gate.await()
            row(id = "new", name = "Name", prompt = "Prompt", project = null).toString()
        }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        editor.save()
        runCurrent()
        assertTrue(editor.saving)
        assertEquals(1, server.createCount())
        gate.complete(Unit)
        runCurrent()
        assertEquals(1, server.createCount())
        assertFalse(editor.saving)
    }

    @Test fun `saved text restores both forms and finds the original`() = runTest {
        val server = Server()
        server.detailRow = row(name = "Old")
        val original = automation(server.detailRow!!)
        val feed = feed(server)
        val editor = AutomationEditor(
            feed,
            server::send,
            backgroundScope,
            AutomationForm.of(original),
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
        editor.form = editor.form.copy(name = "New")
        val text = requireNotNull(editor.saved())
        assertTrue(JSONObject(text).has("form"))
        assertTrue(JSONObject(text).has("initial"))

        val restored = requireNotNull(AutomationEditor.restore(text, feed, server::send, backgroundScope))
        assertEquals("New", restored.form.name)
        assertEquals("Old", JSONObject(text).getJSONObject("initial").getString("name"))
        assertTrue(restored.changed)
        server.write = { row(name = "New").toString() }
        restored.save()
        runCurrent()
        assertEquals("{\"name\":\"New\"}", body(server.requests.last { it.method == "PATCH" }))
    }

    @Test fun `the editor uses the supplied start without reading the feed`() = runTest {
        val server = Server()
        val editor = AutomationEditor(feed(server), server::send, backgroundScope,
            AutomationForm.new("other", "Mars/Phobos"))
        assertEquals("other", editor.form.organization)
        assertEquals("Mars/Phobos", editor.form.zone)
        assertTrue(server.requests.isEmpty())
    }

    @Test fun `a rename ignores an unreadable chat or an unknown target`() = runTest {
        val unreadableRow = row(targetMode = "existing_chat", chat = null).apply { remove("target_chat") }
        val unreadableServer = Server()
        unreadableServer.detailRow = unreadableRow
        unreadableServer.write = { row(name = "New", targetMode = "existing_chat", chat = null).toString() }
        val unreadable = editEditor(unreadableServer, backgroundScope)
        unreadable.form = unreadable.form.copy(name = "New")
        assertTrue(unreadable.problems.isEmpty())
        unreadable.save()
        runCurrent()
        assertEquals("{\"name\":\"New\"}", body(unreadableServer.requests.single()))
        assertTrue(unreadable.result is SaveResult.Saved)

        val unknownServer = Server()
        unknownServer.detailRow = row(targetMode = "unknown", model = null, project = null)
        unknownServer.write = { row(name = "New", targetMode = "unknown", model = null, project = null).toString() }
        val unknown = editEditor(unknownServer, backgroundScope)
        unknown.form = unknown.form.copy(name = "New")
        assertTrue(unknown.problems.isEmpty())
        unknown.save()
        runCurrent()
        assertEquals("{\"name\":\"New\"}", body(unknownServer.requests.single()))
        assertTrue(unknown.result is SaveResult.Saved)
    }

    @Test fun `a missing setting stays changed and a second save sends only it`() = runTest {
        val server = Server()
        server.detailRow = row(name = "Old")
        server.write = { row(name = "Old").toString() }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertTrue(editor.changed)
        assertEquals(setOf(FormField.Name), (editor.result as SaveResult.Saved).missing)

        server.write = { row(name = "New").toString() }
        editor.save()
        runCurrent()
        val writes = server.requests.filter { it.method == "PATCH" }
        assertEquals(2, writes.size)
        assertEquals("{\"name\":\"New\"}", body(writes.last()))
        assertFalse(editor.changed)
    }

    @Test fun `a malformed edit answer is not yet saved when settings remain`() = runTest {
        val server = Server()
        server.detailRow = row(name = "Old")
        server.write = { "not json" }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(SaveResult.NotYet, editor.result)
        assertTrue(editor.changed)
        assertEquals(listOf("PATCH", "GET"), server.requests.map { it.method })
    }

    @Test fun `a lost answer adopts an unchanged prompt before the next save`() = runTest {
        val server = Server()
        server.detailRow = row(name = "Old", prompt = "Original")
        server.write = {
            server.detailRow = row(name = "Old", prompt = "Changed elsewhere")
            throw IOException("offline")
        }
        val editor = editEditor(server, backgroundScope)
        editor.form = editor.form.copy(name = "New")
        editor.save()
        runCurrent()
        assertEquals(SaveResult.NotYet, editor.result)

        server.write = { row(name = "New", prompt = "Changed elsewhere").toString() }
        editor.save()
        runCurrent()
        val writes = server.requests.filter { it.method == "PATCH" }
        assertEquals(2, writes.size)
        assertEquals("{\"name\":\"New\"}", body(writes.last()))
    }

    @Test fun `a saved edit without an owner cannot be restored`() = runTest {
        val server = Server()
        val original = automation(row())
        val editor = AutomationEditor(
            feed(server), server::send, backgroundScope, AutomationForm.of(original),
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
        val saved = JSONObject(requireNotNull(editor.saved()))
        assertEquals(original.ownerId, saved.getJSONObject("original").getString("owner"))
        saved.getJSONObject("original").remove("owner")
        assertNull(AutomationEditor.restore(saved.toString(), feed(server), server::send, backgroundScope))
    }

    @Test fun `an organization validation is a field only for a new form`() = runTest {
        val editServer = Server()
        editServer.detailRow = row()
        editServer.write = {
            throw HttpFailure(400, "Bad", "Detail", validations = 1,
                fields = mapOf("organization_id" to "bad organization"))
        }
        val edit = editEditor(editServer, backgroundScope)
        edit.form = edit.form.copy(name = "New")
        edit.save()
        runCurrent()
        assertTrue(edit.fieldErrors.isEmpty())
        assertEquals(SaveResult.NotSaved("Bad", "bad organization"), edit.result)
        assertEquals(listOf("PATCH"), editServer.requests.map { it.method })

        val createServer = Server()
        createServer.write = {
            throw HttpFailure(400, "Bad", "Detail", validations = 1,
                fields = mapOf("organization_id" to "bad organization"))
        }
        val (create, _) = newEditor(createServer, backgroundScope)
        create.save()
        runCurrent()
        assertEquals("bad organization", create.fieldErrors[FormField.Organization])
        assertEquals(listOf("POST"), createServer.requests.map { it.method })
    }

    @Test fun `a forbidden edit forgets access without an automation row`() = runTest {
        val server = Server()
        val original = automation(row())
        server.detailRow = row()
        val feed = feed(server)
        feed.checkAccess(original)
        server.requests.clear()
        val editor = AutomationEditor(
            feed,
            server::send,
            backgroundScope,
            AutomationForm.of(original),
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
        editor.form = editor.form.copy(name = "New")
        server.write = { throw HttpFailure(403, "Forbidden") }
        editor.save()
        runCurrent()
        assertFalse(feed.access.containsKey("owner:org"))
        assertEquals(listOf("PATCH", "GET"), server.requests.map { it.method })
    }

    @Test fun `a cancelled save clears saving`() = runTest {
        val server = Server()
        val scope = CoroutineScope(coroutineContext + Job())
        val (editor, _) = newEditor(server, scope)
        editor.save()
        assertTrue(editor.saving)
        scope.cancel()
        runCurrent()
        assertFalse(editor.saving)
    }

    @Test fun `restore is cached only and handles new edit deleted and broken text`() = runTest {
        val server = Server()
        val original = automation(row(name = "Old"))
        val feed = feed(server)
        val editor = AutomationEditor(
            feed,
            server::send,
            backgroundScope,
            AutomationForm.of(original),
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
        editor.form = editor.form.copy(name = "New")
        val text = requireNotNull(editor.saved())
        val restored = requireNotNull(AutomationEditor.restore(text, feed, server::send, backgroundScope))
        assertEquals("New", restored.form.name)
        assertTrue(server.requests.isEmpty())

        feed.show(original)
        feed.remove(AutomationRef(original.organizationId, original.id))
        val deleted = requireNotNull(AutomationEditor.restore(text, feed, server::send, backgroundScope))
        assertEquals(SaveResult.Gone, deleted.result)
        assertTrue(server.requests.isEmpty())

        assertNull(AutomationEditor.restore("broken", feed, server::send, backgroundScope))
        assertTrue(server.requests.isEmpty())

        val (created, _) = newEditor(server, backgroundScope)
        val newText = requireNotNull(created.saved())
        val newRestored = requireNotNull(AutomationEditor.restore(newText, feed, server::send, backgroundScope))
        assertEquals(created.form, newRestored.form)
        assertTrue(server.requests.isEmpty())
    }

    @Test fun `restore does not read legacy keys or day names`() = runTest {
        val server = Server()
        val (editor, _) = newEditor(server, backgroundScope)
        val saved = JSONObject(requireNotNull(editor.saved()))
        val form = saved.getJSONObject("form")
        form.put("organization_id", "legacy")
        form.put("target_mode", "existing_chat")
        form.put("new_chat_model_config_id", "legacy-model")
        form.remove("organization")
        form.remove("mode")
        form.remove("model")
        form.getJSONObject("schedule").put("days", JSONArray().put("MONDAY"))
        val restored = requireNotNull(AutomationEditor.restore(saved.toString(), feed(server), server::send, backgroundScope))
        assertEquals("", restored.form.organization)
        assertEquals(TargetMode.NewChat, restored.form.mode)
        assertNull(restored.form.model)
        assertTrue(restored.form.schedule.days.isEmpty())
    }

    @Test fun `forms create edit close and restore one open editor`() = runTest {
        val server = Server()
        val forms = AutomationForms(feed(server), server::send, backgroundScope)
        forms.create("org", "UTC")
        val created = requireNotNull(forms.open)
        assertEquals("org", created.form.organization)
        assertEquals("UTC", created.form.zone)
        assertNotNull(forms.choices)
        forms.close()
        assertNull(forms.open)
        assertNull(forms.choices)
        assertNull(forms.saved())

        val original = automation(row(name = "Original"))
        forms.edit(original)
        assertEquals("Original", forms.open!!.form.name)
        assertNotNull(forms.choices)
        val editText = forms.saved()!!
        assertEquals(original.id, JSONObject(editText).getJSONObject("original").getString("id"))
        forms.close()
        assertNull(forms.choices)
        forms.restore(editText)
        assertEquals("Original", forms.open!!.form.name)
        assertNotNull(forms.choices)
        val opened = forms.open
        forms.restore(editText)
        assertSame(opened, forms.open)
        forms.restore("broken")
        assertSame(opened, forms.open)
        forms.close()
        assertNull(forms.choices)
        forms.restore("broken")
        assertNull(forms.open)
        assertNull(forms.choices)
    }

    @Test fun `create permission is kept while it is loaded again`() = runTest {
        val server = Server()
        val feed = feed(server)
        feed.refresh()
        server.requests.clear()
        val gate = CompletableDeferred<Unit>()
        var calls = 0
        val forms = AutomationForms(feed, server::send, backgroundScope, canCreate = {
            calls++
            if (calls == 1) listOf(organization) else {
                gate.await()
                listOf(organization)
            }
        })
        forms.loadCreateOrganizations()
        assertEquals(listOf(organization), forms.createOrganizations)

        val reloading = backgroundScope.launch { forms.loadCreateOrganizations() }
        runCurrent()
        assertEquals(listOf(organization), forms.createOrganizations)
        gate.complete(Unit)
        reloading.join()
        assertEquals(listOf(organization), forms.createOrganizations)
        assertEquals(2, calls)
    }

    @Test fun `create permission is kept when reloading fails`() = runTest {
        val server = Server()
        var calls = 0
        val forms = AutomationForms(feed(server), server::send, backgroundScope, canCreate = {
            calls++
            if (calls == 1) listOf(organization) else throw IOException("offline")
        })
        forms.loadCreateOrganizations()
        assertEquals(listOf(organization), forms.createOrganizations)
        forms.loadCreateOrganizations()
        assertEquals(listOf(organization), forms.createOrganizations)
        assertEquals(2, calls)
    }

    @Test fun `offline create permission load keeps without requesting`() = runTest {
        val server = Server()
        var calls = 0
        val forms = AutomationForms(feed(server), server::send, backgroundScope, canCreate = {
            calls++
            listOf(organization)
        })
        forms.loadCreateOrganizations()
        assertEquals(listOf(organization), forms.createOrganizations)
        forms.loadCreateOrganizations(online = false)
        assertEquals(listOf(organization), forms.createOrganizations)
        assertEquals(1, calls)
    }

    @Test fun `create permission load does not refresh an empty feed`() = runTest {
        val server = Server()
        val feed = AutomationFeed(origin, send = server::send, organizations = { emptyList() })
        var calls = 0
        val forms = AutomationForms(feed, server::send, backgroundScope, canCreate = {
            calls++
            listOf(organization)
        })
        forms.loadCreateOrganizations()
        assertEquals(listOf(organization), forms.createOrganizations)
        assertEquals(1, calls)
        assertTrue(server.requests.isEmpty())
    }

    @Test fun `saved form stops at the saved state limit`() = runTest {
        val server = Server()
        val forms = AutomationForms(feed(server), server::send, backgroundScope)
        forms.create("org", "UTC")
        val editor = requireNotNull(forms.open)
        val initialLength = requireNotNull(forms.saved()).length
        editor.form = editor.form.copy(prompt = "x".repeat(100_000 - initialLength))
        assertEquals(100_000, forms.saved()?.length)
        editor.form = editor.form.copy(prompt = editor.form.prompt + "x")
        assertNull(forms.saved())
        assertNotNull(forms.open)
    }

    @Test fun `saved text flow respects the limit and close`() = runTest {
        val server = Server()
        val forms = AutomationForms(feed(server), server::send, backgroundScope)
        forms.create("org", "UTC")
        val editor = requireNotNull(forms.open)
        val emitted = mutableListOf<String?>()
        backgroundScope.launch {
            forms.savedText.collect { emitted += it }
        }
        runCurrent()
        val short = requireNotNull(emitted.last())
        assertTrue(short.length < 100_000)
        assertSame(editor, forms.open)

        editor.form = editor.form.copy(prompt = "x".repeat(100_001 - short.length))
        Snapshot.sendApplyNotifications()
        runCurrent()
        assertNull(emitted.last())
        assertSame(editor, forms.open)

        editor.form = editor.form.copy(prompt = "")
        Snapshot.sendApplyNotifications()
        runCurrent()
        assertEquals(short, emitted.last())
        assertSame(editor, forms.open)

        forms.close()
        Snapshot.sendApplyNotifications()
        runCurrent()
        assertNull(emitted.last())
        assertNull(forms.open)
    }

    @Test fun `forms do not replace an open editor while it is saving`() = runTest {
        val server = Server()
        val gate = CompletableDeferred<Unit>()
        server.write = {
            gate.await()
            row(id = "new", name = "Name", prompt = "Prompt", project = null).toString()
        }
        val forms = AutomationForms(feed(server), server::send, backgroundScope)
        forms.create("org", "UTC")
        val opened = requireNotNull(forms.open)
        opened.form = opened.form.copy(name = "Name", prompt = "Prompt", model = "model", project = null)
        opened.save()
        runCurrent()
        assertTrue(opened.saving)
        forms.create("other", "UTC")
        forms.edit(automation(row(id = "other")))
        assertSame(opened, forms.open)
        gate.complete(Unit)
        runCurrent()
        assertFalse(opened.saving)
    }

    @Test fun `a restored edit saves with only the patch request`() = runTest {
        val server = Server()
        val original = automation(row(name = "Old"))
        val feed = feed(server)
        val editor = AutomationEditor(
            feed,
            server::send,
            backgroundScope,
            AutomationForm.of(original),
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
        editor.form = editor.form.copy(name = "New")
        val text = requireNotNull(editor.saved())
        val restored = requireNotNull(AutomationEditor.restore(text, feed, server::send, backgroundScope))
        server.write = { row(name = "New").toString() }
        restored.save()
        runCurrent()
        assertEquals(listOf("PATCH"), server.requests.map { it.method })
        assertEquals("{\"name\":\"New\"}", body(server.requests.single()))
    }


    @Test fun `chat title is saved and restored`() = runTest {
        val server = Server()
        val start = AutomationForm.new("org", "UTC").copy(
            name = "Name", prompt = "Prompt", mode = TargetMode.ExistingChat,
            chat = "chat", chatTitle = "Chosen chat",
        )
        val editor = AutomationEditor(feed(server), server::send, backgroundScope, start)
        val text = requireNotNull(editor.saved())
        val restored = requireNotNull(AutomationEditor.restore(text, feed(server), server::send, backgroundScope))
        assertEquals(start, restored.form)
        assertEquals("Chosen chat", JSONObject(text).getJSONObject("form").getString("chatTitle"))
        assertTrue(server.requests.isEmpty())
    }

    @Test fun `chat title alone does not change a new form`() = runTest {
        val server = Server()
        val start = AutomationForm.new("org", "UTC").copy(
            name = "Name", prompt = "Prompt", mode = TargetMode.ExistingChat,
            chat = "chat", chatTitle = "Chosen chat",
        )
        val editor = AutomationEditor(feed(server), server::send, backgroundScope, start)
        editor.form = editor.form.copy(chatTitle = "Another title")
        assertFalse(editor.changed)
        editor.save()
        runCurrent()
        assertTrue(server.requests.isEmpty())
    }

    @Test fun `chat title alone does not change an edited form`() = runTest {
        val server = Server()
        val original = automation(row(targetMode = "existing_chat", chat = "chat"))
        val start = AutomationForm.of(original)
        val editor = AutomationEditor(
            feed(server), server::send, backgroundScope, start,
            Edited(AutomationRef(original.organizationId, original.id), original.kind, original.enabled, original.ownerId),
        )
        editor.form = editor.form.copy(chatTitle = "Another title")
        assertFalse(editor.changed)
        editor.save()
        runCurrent()
        assertTrue(server.requests.isEmpty())
    }

    @Test fun `chat title is not sent and is cleared with the chat`() {
        val original = AutomationForm.new("org", "UTC").copy(
            name = "Name", prompt = "Prompt", mode = TargetMode.ExistingChat,
            chat = "chat", chatTitle = "Old title",
        )
        val chosen = original.withChat("chat", "Chosen chat")
        assertFalse(chosen.createBody().has("chatTitle"))
        assertFalse(chosen.copy(name = "New").changes(original, AutomationKind.Schedule).has("chatTitle"))
        assertNull(chosen.withChat(null).chatTitle)
        assertNull(chosen.inOrganization("other").chatTitle)

        val blankRow = row(targetMode = "existing_chat", chat = "chat")
        blankRow.getJSONObject("target_chat").put("title", "")
        assertEquals("", AutomationForm.of(automation(blankRow)).chatTitle)
        val unreadableRow = row(targetMode = "existing_chat", chat = null).apply { remove("target_chat") }
        assertNull(AutomationForm.of(automation(unreadableRow)).chatTitle)
    }


    @Test fun `an in flight create restores as uncertain`() = runTest {
        val server = Server()
        val gate = CompletableDeferred<Unit>()
        server.write = {
            gate.await()
            row(id = "new", name = "Name", prompt = "Prompt", project = null).toString()
        }
        val (editor, feed) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertTrue(editor.saving)
        assertTrue(editor.unsureCreate)
        val text = requireNotNull(editor.saved())
        assertTrue(JSONObject(text).getBoolean("unsureCreate"))

        val restored = requireNotNull(AutomationEditor.restore(text, feed, server::send, backgroundScope))
        assertTrue(restored.unsureCreate)
        assertEquals(SaveResult.MayExist, restored.result)
        gate.complete(Unit)
        runCurrent()
    }

    @Test fun `may exist survives a draft restore`() = runTest {
        val server = Server()
        server.write = { throw IOException("offline") }
        val (editor, feed) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertTrue(editor.unsureCreate)

        val restored = requireNotNull(AutomationEditor.restore(
            requireNotNull(editor.saved()), feed, server::send, backgroundScope,
        ))
        assertTrue(restored.unsureCreate)
        assertEquals(SaveResult.MayExist, restored.result)
    }

    @Test fun `a create conflict clears the uncertainty`() = runTest {
        val server = Server()
        server.write = { throw HttpFailure(409, "conflict") }
        val (editor, feed) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertFalse(editor.unsureCreate)
        assertTrue(editor.result is SaveResult.NotSaved)
        assertEquals(listOf("POST"), server.requests.map { it.method })

        val restored = requireNotNull(AutomationEditor.restore(
            requireNotNull(editor.saved()), feed, server::send, backgroundScope,
        ))
        assertFalse(restored.unsureCreate)
        assertNull(restored.result)
    }

    @Test fun `a refusal after a lost create keeps uncertainty`() = runTest {
        val server = Server()
        server.write = { throw IOException("offline") }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertTrue(editor.unsureCreate)

        server.write = { throw HttpFailure(409, "conflict") }
        editor.save()
        runCurrent()
        assertTrue(editor.unsureCreate)
        assertTrue(automationCreateConfirmation(editor.unsureCreate, editor.problems))
        assertEquals(listOf("POST", "GET", "POST"), server.requests.map { it.method })
    }

    @Test fun `a field validation after a lost create keeps uncertainty`() = runTest {
        val server = Server()
        server.write = { throw IOException("offline") }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertTrue(editor.unsureCreate)

        server.write = {
            throw HttpFailure(400, "Bad", "Detail", validations = 1,
                fields = mapOf("name" to "bad name"))
        }
        editor.save()
        runCurrent()
        assertTrue(editor.unsureCreate)
        assertEquals("bad name", editor.fieldErrors[FormField.Name])
        assertTrue(automationCreateConfirmation(editor.unsureCreate, editor.problems))
        assertEquals(listOf("POST", "GET", "POST"), server.requests.map { it.method })
    }

    @Test fun `a refusal after a restored lost create keeps uncertainty`() = runTest {
        val server = Server()
        server.write = { throw IOException("offline") }
        val (editor, feed) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertTrue(editor.unsureCreate)

        val restored = requireNotNull(AutomationEditor.restore(
            requireNotNull(editor.saved()), feed, server::send, backgroundScope,
        ))
        assertTrue(restored.unsureCreate)
        server.write = { throw HttpFailure(409, "conflict") }
        restored.save()
        runCurrent()
        assertTrue(restored.unsureCreate)
        assertTrue(automationCreateConfirmation(restored.unsureCreate, restored.problems))
        assertEquals(listOf("POST", "GET", "POST"), server.requests.map { it.method })
    }

    @Test fun `a successful create after a refusal clears uncertainty`() = runTest {
        val server = Server()
        server.write = { throw IOException("offline") }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertEquals(SaveResult.MayExist, editor.result)
        assertTrue(editor.unsureCreate)

        server.write = { throw HttpFailure(409, "conflict") }
        editor.save()
        runCurrent()
        assertTrue(editor.unsureCreate)

        server.write = { row(id = "new", name = "Name", prompt = "Prompt", project = null).toString() }
        editor.save()
        runCurrent()
        assertFalse(editor.unsureCreate)
        assertTrue(editor.result is SaveResult.Saved)
        assertEquals(listOf("POST", "GET", "POST", "POST", "GET"), server.requests.map { it.method })
    }

    @Test fun `a saved create has no draft to restore`() = runTest {
        val server = Server()
        server.write = { row(id = "new", name = "Name", prompt = "Prompt", project = null).toString() }
        val (editor, _) = newEditor(server, backgroundScope)
        editor.save()
        runCurrent()
        assertTrue(editor.result is SaveResult.Saved)
        assertFalse(editor.unsureCreate)
        assertNull(editor.saved())
    }

    @Test fun `an unknown target stays locked through restore and is not sent`() = runTest {
        val server = Server()
        server.detailRow = row(targetMode = "unknown", model = null, project = null)
        val original = automation(requireNotNull(server.detailRow))
        val feed = feed(server)
        val editor = AutomationEditor(
            feed,
            server::send,
            backgroundScope,
            AutomationForm.of(original),
            Edited(
                AutomationRef(original.organizationId, original.id), original.kind,
                original.enabled, original.ownerId, targetKnown = false,
            ),
        )
        assertFalse(editor.edited!!.targetKnown)
        assertFalse(editor.form.targetKnown)
        val text = requireNotNull(editor.saved())
        val saved = JSONObject(text)
        assertFalse(saved.getJSONObject("form").getBoolean("targetKnown"))
        assertFalse(saved.getJSONObject("initial").getBoolean("targetKnown"))
        assertFalse(saved.getJSONObject("original").getBoolean("targetKnown"))
        saved.getJSONObject("form").remove("targetKnown")
        saved.getJSONObject("initial").remove("targetKnown")
        val restored = requireNotNull(AutomationEditor.restore(
            saved.toString(), feed, server::send, backgroundScope,
        ))
        assertFalse(restored.edited!!.targetKnown)
        assertFalse(restored.form.targetKnown)

        restored.form = restored.form.copy(name = "New")
        server.write = {
            row(targetMode = "unknown", model = null, project = null, name = "New").toString()
        }
        restored.save()
        runCurrent()
        val sent = JSONObject(body(server.requests.single()))
        assertEquals(setOf("name"), sent.keys().asSequence().toSet())
        assertFalse(sent.has("target_mode"))
        assertTrue(restored.result is SaveResult.Saved)
    }


}
