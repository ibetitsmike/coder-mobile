package com.coder.agents.automations

import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.Organization
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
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
        val editor = AutomationEditor(feed, server::send, scope)
        editor.form = editor.form.copy(organization = organization.id, name = "Name", prompt = "Prompt",
            model = "model", project = null, zone = "UTC")
        return editor to feed
    }

    private fun editEditor(server: Server, scope: CoroutineScope): AutomationEditor {
        val original = automation(requireNotNull(server.detailRow))
        return AutomationEditor(feed(server), server::send, scope, original)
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
        assertEquals(listOf("PATCH", "GET"), server.requests.map { it.method })
        editor.form = editor.form.copy(name = "Newer")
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
        assertEquals(SaveResult.NotSaved(null, null), missing.result)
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
        val editor = AutomationEditor(feed, server::send, backgroundScope, original)
        editor.form = editor.form.copy(name = "New")
        val text = editor.saved()
        assertTrue(JSONObject(text).has("form"))
        assertTrue(JSONObject(text).has("initial"))

        val restored = AutomationEditor(feed, server::send, backgroundScope)
        restored.restore(text)
        assertEquals("New", restored.form.name)
        assertEquals("Old", JSONObject(text).getJSONObject("initial").getString("name"))
        assertTrue(restored.changed)
        server.write = { row(name = "New").toString() }
        restored.save()
        runCurrent()
        assertEquals("{\"name\":\"New\"}", body(server.requests.last { it.method == "PATCH" }))
    }
}
