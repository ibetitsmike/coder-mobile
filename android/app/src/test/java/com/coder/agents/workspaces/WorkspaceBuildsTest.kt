package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.assertBody
import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkspaceBuildsTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val latest = JSONObject("""{"id":"b","transition":"start","status":"running","job":{"status":"succeeded"},
        "template_version_id":"v1","workspace_id":"w"}""")
    private val workspace = JSONObject("""{"id":"w","name":"dev","owner_id":"u","owner_name":"user","template_id":"t",
        "template_name":"Linux","template_active_version_id":"v2"}""").put("latest_build", latest)
    private val mutations = mutableListOf<Request>()
    private var stoppedId = "stop"
    private var stoppedJob = "succeeded"
    private var startedId = "start"
    private var startedJob = "succeeded"
    private var allowed = true
    private var evaluated = "{}"
    private var evaluationError: IOException? = null
    private var startError: HttpFailure? = null
    private var refreshes = 0
    private val builds = WorkspaceBuilds(origin) { request ->
        when (val path = request.url.encodedPath) {
            "/api/v2/workspaces/w" -> workspace.toString()
            "/api/v2/authcheck" -> """{"update":$allowed,"start":$allowed,"stop":$allowed}"""
            "/api/v2/templates/t" -> """{"id":"t","active_version_id":"v2"}"""
            "/api/v2/templateversions/v2" -> """{"id":"v2","template_id":"t","message":"New release"}"""
            "/api/v2/templateversions/v1/dynamic-parameters/evaluate", "/api/v2/templateversions/v2/dynamic-parameters/evaluate" -> {
                evaluationError?.let { throw it }
                evaluated
            }
            "/api/v2/workspaces/w/builds" -> {
                mutations.add(request)
                val data = JSONObject(Buffer().also { request.body!!.writeTo(it) }.readUtf8())
                if (data.getString("transition") == "stop") {
                    latest.put("id", stoppedId).put("transition", "stop").put("status", "stopped")
                        .put("job", JSONObject().put("status", stoppedJob))
                    """{"id":"stop","workspace_id":"w","transition":"stop"}"""
                } else {
                    startError?.let { throw it }
                    latest.put("id", startedId).put("transition", "start").put("status", "running")
                        .put("job", JSONObject().put("status", startedJob))
                    """{"id":"start","workspace_id":"w","transition":"start"}"""
                }
            }
            "/api/v2/workspacebuilds/b/cancel" -> { mutations.add(request); "{}" }
            "/api/v2/workspaces/w/dormant" -> { mutations.add(request); "{}" }
            else -> error(path)
        }
    }

    @Test fun `alert opens the original build only for the owning workspace`() = runBlocking {
        val alerts = WorkspaceBuilds(origin) { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces/w" -> workspace.toString()
                "/api/v2/workspacebuilds/old" -> """{"id":"old","workspace_id":"w","status":"failed"}"""
                else -> error("unexpected request")
            }
        }
        assertNull(alerts.alertedBuild("w", "old", "someone-else"))
        assertEquals("b", alerts.alertedBuild("w", "b", "u")?.build?.id)
        assertEquals("old", alerts.alertedBuild("w", "old", "u")?.build?.id)
    }

    private fun run(action: WorkspaceAction, row: Workspace = decodeWorkspace(workspace)) = runBlocking {
        builds.run(row, action) { refreshes++ }
    }

    @Test fun `restart and failed start retry wait for the matching cleanup before starting`() {
        run(WorkspaceAction.Restart)
        latest.put("id", "b").put("status", "failed").put("transition", "start")
        run(WorkspaceAction.Retry)
        assertEquals(3, refreshes)
        assertEquals(4, mutations.size)
        mutations.chunked(2).forEach { (stop, start) ->
            stop.assertBody("""{"transition":"stop"}""")
            start.assertBody("""{"transition":"start","template_version_id":"v1","reason":"dashboard"}""")
        }
    }

    @Test fun `restart reports a failed or replaced start but respects cancellation without another write`() {
        for (state in listOf("failed", "canceled", "succeeded")) {
            startedJob = state
            if (state == "succeeded") startedId = "replaced"
            when (state) {
                "failed" -> assertThrows(IOException::class.java) { run(WorkspaceAction.Restart) }
                "canceled" -> run(WorkspaceAction.Restart)
                else -> assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Restart) }
            }
            assertEquals(2, mutations.size)
            mutations.clear()
        }
    }

    @Test fun `failed stop retry never starts`() {
        latest.put("status", "failed").put("transition", "stop")
        run(WorkspaceAction.Retry)
        mutations.single().assertBody("""{"transition":"stop"}""")
    }

    @Test fun `canceling a restart ends the sequence without a spurious error or a start`() {
        for (state in listOf("canceling", "canceled")) {
            stoppedJob = state
            run(WorkspaceAction.Restart)
            mutations.single().assertBody("""{"transition":"stop"}""")
            mutations.clear()
            latest.put("id", "b").put("transition", "start").put("status", "running")
        }
    }

    @Test fun `failed unknown or replaced stop never starts`() {
        for (job in listOf("failed", "unknown", "succeeded")) {
            mutations.clear()
            latest.put("id", "b").put("transition", "start").put("status", "running")
            stoppedJob = job
            if (job == "succeeded") stoppedId = "another"
            assertThrows(Exception::class.java) { run(WorkspaceAction.Restart) }
            mutations.single().assertBody("""{"transition":"stop"}""")
        }
    }

    @Test fun `stale confirmations and revoked access fail before any mutation`() {
        val row = decodeWorkspace(workspace)
        latest.put("id", "replacement")
        assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Stop, row) }
        latest.put("id", "b")
        allowed = false
        assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Stop, row) }
        assertTrue(mutations.isEmpty())
    }

    @Test fun `activation fails on a replaced workspace or revoked update access before any mutation`() {
        workspace.put("dormant_at", "2026-01-01T00:00:00Z")
        val row = decodeWorkspace(workspace)
        workspace.remove("dormant_at")
        assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Activate, row) }
        workspace.put("dormant_at", "2026-01-01T00:00:00Z").put("owner_id", "someone-else")
        assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Activate, row) }
        workspace.put("owner_id", "u")
        allowed = false
        assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Activate, row) }
        assertTrue(mutations.isEmpty())
        assertEquals(0, refreshes)
    }

    @Test fun `activation sends only the dormant toggle and does not start a build`() {
        workspace.put("dormant_at", "2026-01-01T00:00:00Z")
        run(WorkspaceAction.Activate)
        val request = mutations.single()
        assertEquals("PUT", request.method)
        assertEquals("/api/v2/workspaces/w/dormant", request.url.encodedPath)
        request.assertBody("""{"dormant":false}""")
        assertEquals(0, refreshes)
    }

    @Test fun `update validates version identity before stopping and submits empty parameter values`() {
        workspace.put("outdated", true).put("template_active_version_id", "old")
        assertThrows(IllegalStateException::class.java) { run(WorkspaceAction.Update) }
        assertTrue(mutations.isEmpty())
        workspace.put("template_active_version_id", "v2")
        assertEquals("New release", runBlocking { builds.releaseNotes(decodeWorkspace(workspace)) })
        run(WorkspaceAction.Update)
        mutations.first().assertBody("""{"transition":"stop"}""")
        mutations.last().assertBody("""{"transition":"start","template_version_id":"v2","rich_parameter_values":[]}""")
    }

    @Test fun `one-time parameters ask before stopping and validation errors hand off after a rejected start`() {
        evaluated = """{"parameters":[{"name":"cpu"},{"name":"cache","ephemeral":true}]}"""
        val prompt = assertThrows(EphemeralParameters::class.java) { run(WorkspaceAction.Restart) }
        assertEquals(WorkspaceAction.Restart, prompt.action)
        assertEquals(listOf("cache"), prompt.parameters.map { it.name })
        assertTrue(mutations.isEmpty())
        runBlocking { builds.run(decodeWorkspace(workspace), WorkspaceAction.Restart, asked = true) {} }
        assertEquals(2, mutations.size)
        mutations.clear()
        latest.put("status", "stopped").put("transition", "stop")
        workspace.put("outdated", true)
        evaluationError = HttpFailure(404)
        startError = HttpFailure(400, validations = 1)
        val refused = assertThrows(ParametersRequired::class.java) { run(WorkspaceAction.Update) }
        assertEquals("v2" to true, refused.version to refused.update)
        assertSame(startError, refused.refusal)
        startError = HttpFailure(400)
        assertSame(startError, assertThrows(HttpFailure::class.java) { run(WorkspaceAction.Start) })
        evaluationError = SessionExpired()
        assertThrows(SessionExpired::class.java) { run(WorkspaceAction.Start) }
        assertEquals(2, mutations.size)
    }

    @Test fun `cancel submits only the checked job state`() {
        latest.put("status", "pending").put("job", JSONObject().put("status", "pending"))
        run(WorkspaceAction.Cancel)
        assertEquals("expect_status=pending", mutations.single().url.query)
    }

    @Test fun `empty pages and overlap keep the last precise log cursor without repeating lines`() = runBlocking {
        val build = decodeWorkspace(workspace).build
        val expected = ArrayDeque(listOf(null, "after=9007199254740993", "after=9007199254740993"))
        val source = WorkspaceBuilds(origin) { request ->
            assertEquals("GET", request.method)
            assertEquals("/api/v2/workspacebuilds/b/logs", request.url.encodedPath)
            assertEquals(expected.removeFirst(), request.url.query)
            when (expected.size) {
                2 -> """[{"id":9007199254740993,"stage":"Build","log_level":"info","output":"first"}]"""
                1 -> "[]"
                else -> """[{"id":9007199254740993,"output":"first"},
                    {"id":9007199254740997,"stage":"End","log_level":"warn","output":"last"},
                    {"id":9007199254740997,"output":"last"}]"""
            }
        }
        val lines = source.logs(build).toMutableList()
        repeat(2) { lines.addAll(source.logs(build, lines.last().id)) }
        assertEquals(listOf(
            BuildLogLine(9007199254740993L, "Build", "info", "first"),
            BuildLogLine(9007199254740997L, "End", "warn", "last"),
        ), lines)
    }

    @Test fun `invalid or unordered ids reject the entire page before advancing the cursor`() {
        val build = decodeWorkspace(workspace).build
        for (id in listOf(null, "null", "\"5\"", "0", "-4", "1.5", "9223372036854775808", "3")) {
            val field = id?.let { "\"id\":$it," }.orEmpty()
            val source = WorkspaceBuilds(origin) { """[{"id":5,"output":"a"},{${field}"output":"b"}]""" }
            assertThrows(JSONException::class.java) { runBlocking { source.logs(build) } }
        }
    }

    @Test fun `missing stage and level decode to empty and missing output rejects the page`() {
        val build = decodeWorkspace(workspace).build
        val source = WorkspaceBuilds(origin) {
            """[{"id":7,"output":"only"},{"id":8,"stage":"","log_level":"","output":"full"}]"""
        }
        assertEquals(listOf(
            BuildLogLine(7L, "", "", "only"),
            BuildLogLine(8L, "", "", "full"),
        ), runBlocking { source.logs(build) })
        val broken = WorkspaceBuilds(origin) { """[{"id":7,"stage":"Build"}]""" }
        assertThrows(JSONException::class.java) { runBlocking { broken.logs(build) } }
    }

    @Test fun `site owner is distinct from the workspace owner and organization roles`() = runBlocking {
        latest.put("status", "starting").put("job", JSONObject().put("status", "running"))
        val row = decodeWorkspace(workspace)
        for (org in listOf("org", "")) {
            val source = WorkspaceBuilds(origin) { request ->
                when (request.url.encodedPath) {
                    "/api/v2/authcheck" -> """{"update":true}"""
                    else -> """{"roles":[{"name":"owner","organization_id":"$org"}]}"""
                }
            }
            assertEquals(org.isEmpty(), source.access(row).siteOwner)
        }
    }
}
