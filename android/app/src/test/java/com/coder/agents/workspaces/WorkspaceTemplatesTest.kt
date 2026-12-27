package com.coder.agents.workspaces

import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class WorkspaceTemplatesTest {
    private val dispatcher = StandardTestDispatcher()
    private val origin = "https://coder.example.com".toHttpUrl()
    private val requests = mutableListOf<Pair<String, String>>()
    private var templateRows = JSONArray()
    private var fetched = template("t1", "docker-go", "Go on Docker", "o1", 2)
    private var access = mapOf<String, Boolean>()
    private var templateFailure: Exception? = null
    private var templateGate: CompletableDeferred<Unit>? = null
    private var createGate: CompletableDeferred<Unit>? = null
    private var refreshes = 0

    private fun template(id: String, name: String, title: String, organization: String, developers: Int) = JSONObject()
        .put("id", id).put("name", name).put("display_name", title)
        .put("organization_id", organization).put("organization_name", organization)
        .put("active_version_id", "v1").put("active_user_count", developers)

    private fun rows(vararg rows: JSONObject) = JSONArray().apply { rows.forEach { put(it) } }

    private val workspace = JSONObject("""{"id":"w","name":"dev","owner_id":"u","owner_name":"user",
        "template_id":"t1","template_name":"Go on Docker","latest_build":{"id":"b","workspace_id":"w",
        "status":"stopped","transition":"start","template_version_id":"v1","job":{"status":"succeeded"}}}""")

    private val send: suspend (Request) -> String = { request ->
        val path = request.url.encodedPath
        val body = request.body?.let { Buffer().also { request.body!!.writeTo(it) }.readUtf8() }.orEmpty()
        requests.add(path to body)
        when (path) {
            "/api/v2/templates" -> {
                templateGate?.await()
                templateFailure?.let { throw it }
                templateRows.toString()
            }
            "/api/v2/authcheck" -> {
                val checks = JSONObject(body).getJSONObject("checks")
                val answer = JSONObject()
                for (key in checks.keys()) answer.put(key, access[key] == true)
                answer.toString()
            }
            "/api/v2/templates/t1" -> fetched.toString()
            "/api/v2/templateversions/v1/presets", "/api/v2/templateversions/v1/external-auth" -> "[]"
            "/api/v2/templateversions/v1/dynamic-parameters/evaluate" -> """{"parameters":[]}"""
            "/api/v2/users/u/workspaces" -> {
                createGate?.await()
                workspace.toString()
            }
            else -> error(path)
        }
    }

    private val templates = WorkspaceTemplates(origin, "u", decoding = dispatcher, send = send)
    private val creation = WorkspaceCreation(origin, "u", dispatcher, send)

    private fun persistedTemplates(saved: MutableMap<String, String?>, writes: MutableList<Pair<String, String?>>) =
        WorkspaceTemplates(origin, "u", read = saved::get, save = { key, value ->
            if (value == null) saved.remove(key) else saved[key] = value
            writes += key to value
        }, decoding = dispatcher, send = send)

    private suspend fun TestScope.openCreator(): WorkspaceCreator {
        templateRows = rows(template("t1", "docker-go", "Go on Docker", "o1", 2))
        fetched = templateRows.getJSONObject(0)
        access = mapOf("o1" to true)
        templates.refresh()
        advanceUntilIdle()
        assertNull(templates.failure)
        return WorkspaceCreator(templates, creation, this) { refreshes++ }
    }

    @Test fun `only templates of organizations that allow it show, the most used first`() = runTest(dispatcher) {
        templateRows = rows(
            template("t1", "first", "First", "o1", 2),
            template("t2", "second", "Second", "o1", 5),
            template("t3", "third", "Third", "o1", 2),
            template("t4", "other", "Other", "o2", 99),
        )
        access = mapOf("o1" to true, "o2" to false)
        templates.refresh()
        advanceUntilIdle()
        assertEquals(listOf("t2", "t1", "t3"), templates.all?.map { it.id })
        assertEquals(listOf("t2", "t1", "t3"), templates.of("o1")?.map { it.id })
        assertTrue(templates.of("o2").orEmpty().isEmpty())
        assertFalse(templates.denied)
        val body = requests.last { it.first == "/api/v2/authcheck" }.second
        val checks = JSONObject(body).getJSONObject("checks")
        assertEquals(setOf("o1", "o2"), checks.keys().asSequence().toSet())
        for (id in listOf("o1", "o2")) {
            val check = checks.getJSONObject(id)
            assertEquals("create", check.getString("action"))
            val resource = check.getJSONObject("object")
            assertEquals("workspace", resource.getString("resource_type"))
            assertEquals("u", resource.getString("owner_id"))
            assertEquals(id, resource.getString("organization_id"))
            assertEquals(setOf("resource_type", "owner_id", "organization_id"), resource.keys().asSequence().toSet())
        }
    }

    @Test fun `a user who may create nothing is denied`() = runTest(dispatcher) {
        templateRows = rows(
            template("t1", "first", "First", "o1", 2),
            template("t2", "second", "Second", "o2", 5),
        )
        access = mapOf("o1" to false, "o2" to false)
        templates.refresh()
        advanceUntilIdle()
        assertTrue(templates.all.orEmpty().isEmpty())
        assertTrue(templates.denied)
        templateRows = JSONArray()
        requests.clear()
        templates.refresh()
        advanceUntilIdle()
        assertTrue(templates.all.orEmpty().isEmpty())
        assertFalse(templates.denied)
        assertTrue(requests.none { it.first == "/api/v2/authcheck" })
    }

    @Test fun `a failed refresh keeps the templates`() = runTest(dispatcher) {
        templateRows = rows(template("t1", "docker-go", "Go on Docker", "o1", 2))
        access = mapOf("o1" to true)
        templates.refresh()
        advanceUntilIdle()
        val before = templates.all
        templateFailure = IOException("offline")
        templates.refresh()
        advanceUntilIdle()
        assertEquals(before, templates.all)
        assertFalse(templates.denied)
        assertTrue(templates.failure is IOException)
        templateFailure = null
        templates.refresh()
        advanceUntilIdle()
        assertNull(templates.failure)
    }

    @Test fun `a remembered yes shows while the request has not answered`() = runTest(dispatcher) {
        val saved = mutableMapOf<String, String?>("workspaces.creates" to "true")
        val writes = mutableListOf<Pair<String, String?>>()
        val templates = persistedTemplates(saved, writes)
        templateGate = CompletableDeferred()
        val refresh = backgroundScope.launch { templates.refresh() }
        advanceUntilIdle()
        assertTrue(templates.creates)
        assertNull(templates.all)
        refresh.cancel()
        refresh.join()
        assertTrue(templates.creates)
        assertNull(templates.all)
        assertTrue(writes.isEmpty())
    }

    @Test fun `without a remembered answer creates waits for the answer`() = runTest(dispatcher) {
        val saved = mutableMapOf<String, String?>()
        val writes = mutableListOf<Pair<String, String?>>()
        val templates = persistedTemplates(saved, writes)
        val gate = CompletableDeferred<Unit>()
        templateGate = gate
        val refresh = backgroundScope.launch { templates.refresh() }
        advanceUntilIdle()
        assertFalse(templates.creates)
        assertNull(templates.all)
        templateRows = rows(template("t1", "docker-go", "Go on Docker", "o1", 2))
        access = mapOf("o1" to true)
        gate.complete(Unit)
        advanceUntilIdle()
        refresh.join()
        assertTrue(templates.creates)
        assertEquals("true", saved["workspaces.creates"])
    }

    @Test fun `a new no replaces a remembered yes for the next session`() = runTest(dispatcher) {
        val saved = mutableMapOf<String, String?>("workspaces.creates" to "true")
        val writes = mutableListOf<Pair<String, String?>>()
        val templates = persistedTemplates(saved, writes)
        templateRows = rows(template("t1", "docker-go", "Go on Docker", "o1", 2))
        access = mapOf("o1" to false)
        templates.refresh()
        advanceUntilIdle()
        assertFalse(templates.creates)
        assertEquals("false", saved["workspaces.creates"])
        val next = persistedTemplates(saved, writes)
        assertFalse(next.creates)
        assertNull(next.all)
    }

    @Test fun `no templates is a remembered no`() = runTest(dispatcher) {
        val saved = mutableMapOf<String, String?>()
        val writes = mutableListOf<Pair<String, String?>>()
        val templates = persistedTemplates(saved, writes)
        templateRows = JSONArray()
        templates.refresh()
        advanceUntilIdle()
        assertFalse(templates.creates)
        assertEquals("false", saved["workspaces.creates"])
        assertTrue(requests.none { it.first == "/api/v2/authcheck" })
    }

    @Test fun `a failed refresh keeps a remembered yes without saving`() = runTest(dispatcher) {
        val saved = mutableMapOf<String, String?>("workspaces.creates" to "true")
        val writes = mutableListOf<Pair<String, String?>>()
        val templates = persistedTemplates(saved, writes)
        templateFailure = IOException("offline")
        templates.refresh()
        advanceUntilIdle()
        assertTrue(templates.creates)
        assertNull(templates.all)
        assertEquals("true", saved["workspaces.creates"])
        assertTrue(writes.isEmpty())
    }

    @Test fun `forget clears the remembered answer`() = runTest(dispatcher) {
        val saved = mutableMapOf<String, String?>("workspaces.creates" to "true")
        val writes = mutableListOf<Pair<String, String?>>()
        val templates = persistedTemplates(saved, writes)
        assertTrue(templates.creates)
        templates.forget()
        assertFalse(templates.creates)
        assertFalse(saved.containsKey("workspaces.creates"))
        assertEquals(listOf("workspaces.creates" to null), writes)
        val next = persistedTemplates(saved, writes)
        assertFalse(next.creates)
    }

    @Test fun `the search finds either name`() {
        val template = decodeTemplate(template("t1", "docker-go", "Go on Docker", "o1", 2))
        assertTrue(template.matches(" GO ON"))
        assertTrue(template.matches("docker-g"))
        assertFalse(template.matches("node"))
        assertTrue(template.matches("   "))
    }

    @Test fun `the creator goes from the list to the form and back`() = runTest(dispatcher) {
        val creator = openCreator()
        creator.show("o1")
        assertTrue(creator.shown)
        assertEquals("o1", creator.organization)
        creator.choose(templates.all!!.single())
        advanceUntilIdle()
        assertNotNull(creator.form)
        assertNull(creator.form!!.failure)
        assertTrue(requests.any { it.first == "/api/v2/templates/t1" })
        creator.back()
        assertNull(creator.form)
        assertTrue(creator.shown)
        creator.back()
        assertFalse(creator.shown)
    }

    @Test fun `going back waits for the request`() = runTest(dispatcher) {
        val creator = openCreator()
        creator.show()
        creator.choose(templates.all!!.single())
        advanceUntilIdle()
        val form = creator.form!!
        form.name = "dev"
        val gate = CompletableDeferred<Unit>()
        createGate = gate
        val job = form.submit()
        assertNotNull(job)
        advanceUntilIdle()
        assertTrue(form.submitting)
        creator.back()
        assertSame(form, creator.form)
        assertTrue(creator.shown)
        gate.complete(Unit)
        advanceUntilIdle()
        job!!.join()
        assertNotNull(form.created)
        assertFalse(form.submitting)
        assertEquals(1, refreshes)
    }
}
