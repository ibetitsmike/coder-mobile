package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.nilUuid
import java.time.Instant
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkspaceHistoryTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val workspaceId = "00000000-0000-0000-0000-00000000000a"

    @Test fun `history gets the exact page, preserves order and opens only deployment build links`() = runBlocking {
        val urls = mutableListOf<String>()
        val builds = WorkspaceBuilds(origin) { request ->
            assertEquals("GET", request.method)
            urls.add(request.url.toString())
            if (urls.size == 1) """[
                {"id":"b2","workspace_id":"$workspaceId","workspace_owner_name":"team","workspace_name":"dev box",
                    "initiator_name":"user","reason":"cli","build_number":2},
                {"id":"b1","workspace_id":"$workspaceId","workspace_owner_name":"team","workspace_name":"dev box",
                    "reason":"future","build_number":1}
            ]""" else "[]"
        }
        val page = builds.history(workspaceId, 0)
        assertEquals(listOf("b2", "b1"), page.map { it.build.id })
        assertEquals(listOf("cli", "future"), page.map { it.reason })
        assertEquals("user", page.first().initiatorName)
        assertEquals("https://coder.example.com/@team/dev%20box/builds/2", page.first().url.toString())
        assertTrue(builds.history(workspaceId, 25).isEmpty())
        val prefix = "https://coder.example.com/api/v2/workspaces/$workspaceId/builds?limit=25&offset="
        assertEquals(listOf(prefix + "0", prefix + "25"), urls)
    }

    @Test fun `history rejects invalid workspace ids and negative offsets`() {
        val requests = BuildRequests(origin)
        assertThrows(IllegalArgumentException::class.java) { requests.history(nilUuid, 0) }
        assertThrows(IllegalArgumentException::class.java) { requests.history("../escape", 0) }
        assertThrows(IllegalArgumentException::class.java) { requests.history(workspaceId, -1) }
    }

    @Test fun `history rows keep every field including unknown statuses`() {
        val row = JSONObject("""{"id":"00000000-0000-0000-0000-00000000000b","workspace_id":"$workspaceId",
            "status":"some-new-status","transition":"start","template_version_id":"00000000-0000-0000-0000-00000000000c",
            "job":{"status":"running","error":"boom","started_at":"2026-06-01T00:00:01Z","completed_at":"2026-06-01T00:00:05Z"},
            "build_number":7,"has_external_agent":true,
            "initiator_id":"00000000-0000-0000-0000-00000000000d","created_at":"2026-06-01T00:00:00Z"}""")
        val build = decodeWorkspaceBuild(row, workspaceId)
        assertEquals(WorkspaceBuild(
            id = "00000000-0000-0000-0000-00000000000b",
            status = BuildStatus.Unknown("some-new-status"),
            transition = "start",
            version = "00000000-0000-0000-0000-00000000000c",
            jobStatus = BuildStatus.Running,
            error = "boom",
            external = true,
            initiator = "00000000-0000-0000-0000-00000000000d",
            created = Instant.parse("2026-06-01T00:00:00Z"),
            number = 7,
            started = Instant.parse("2026-06-01T00:00:01Z"),
            completed = Instant.parse("2026-06-01T00:00:05Z"),
        ), build)
        assertFalse(build.active)
    }

    @Test fun `a build's values follow the version's order and hide what the version masks or does not describe`() = runBlocking {
        val row = decodeWorkspace(JSONObject("""{"id":"$workspaceId","name":"dev","owner_id":"o","owner_name":"team","template_id":"t",
            "template_name":"docker","latest_build":{"id":"b1","workspace_id":"$workspaceId","template_version_id":"v1"}}"""))
        val values = """[{"name":"token","value":"secret"},{"name":"old","value":"x"},{"name":"size","value":"l"}]"""
        fun parameter(name: String, title: String, mask: Boolean) = """{"name":"$name","display_name":"$title","type":"string",
            "form_type":"dropdown","styling":{"mask_input":$mask},"options":[{"name":"Large","value":{"value":"l","valid":true}}]}"""
        val evaluated = """{"parameters":[${parameter("size", "Size", false)},${parameter("token", "Token", true)}]}"""
        fun builds(evaluate: () -> String) = WorkspaceBuilds(origin) { request ->
            if (request.url.pathSegments.last() == "parameters") values else evaluate()
        }
        assertEquals(listOf(BuildValue("Size", "Large"), BuildValue("Token", null), BuildValue("old", null)),
            builds { evaluated }.values(row, row.build))
        assertEquals(listOf(BuildValue("token", null), BuildValue("old", null), BuildValue("size", null)),
            builds { throw HttpFailure(403) }.values(row, row.build))
    }

    @Test fun `history refuses rows for another workspace or with invalid ids`() {
        val row = JSONObject("""{"id":"00000000-0000-0000-0000-00000000000b","workspace_id":"$workspaceId"}""")
        assertThrows(JSONException::class.java) { decodeWorkspaceBuild(row, "00000000-0000-0000-0000-00000000000e") }
        row.put("workspace_id", "../escape")
        assertThrows(JSONException::class.java) { decodeWorkspaceBuild(row, workspaceId) }
        row.put("workspace_id", workspaceId).put("id", nilUuid)
        assertThrows(JSONException::class.java) { decodeWorkspaceBuild(row, workspaceId) }
    }

    @Test fun `unsafe destinations and fractional build numbers cannot produce clickable history`() {
        val item = JSONObject("""{"id":"b","workspace_id":"$workspaceId","workspace_name":"dev",
            "workspace_owner_name":"user","build_number":1}""")
        val builds = WorkspaceBuilds(origin) { "[$item]" }
        for ((field, value) in listOf("workspace_name" to "..", "workspace_owner_name" to "a/b", "build_number" to 0)) {
            val good = item.get(field)
            item.put(field, value)
            assertThrows(IllegalArgumentException::class.java) { runBlocking { builds.history(workspaceId, 0) } }
            item.put(field, good)
        }
        item.put("build_number", 1.5)
        assertThrows(JSONException::class.java) { runBlocking { builds.history(workspaceId, 0) } }
    }

    @Test fun `failure of a later page is not treated as empty history`() {
        val builds = WorkspaceBuilds(origin) { throw HttpFailure(503) }
        assertThrows(HttpFailure::class.java) { runBlocking { builds.history(workspaceId, 25) } }
    }

    @Test fun `dashboard opens the workspace page and build by id targets the pinned REST path`() {
        val requests = BuildRequests(origin)
        assertEquals("https://coder.example.com/@team/dev%20box", requests.dashboard("team", "dev box").toString())
        assertEquals("https://coder.example.com/api/v2/workspacebuilds/$workspaceId",
            requests.buildById(workspaceId).toString())
        for (value in listOf(nilUuid, "../escape", "")) {
            assertThrows(IllegalArgumentException::class.java) { requests.buildById(value) }
        }
        for (value in listOf("../escape", "", "a/b", "x?y")) {
            assertThrows(IllegalArgumentException::class.java) { requests.dashboard(value, "dev") }
            assertThrows(IllegalArgumentException::class.java) { requests.dashboard("team", value) }
        }
    }

    @Test fun `build and startup socket cursors start at different offsets`() {
        val requests = BuildRequests(origin)
        assertEquals("https://coder.example.com/api/v2/workspacebuilds/b/logs?follow=true&after=-1",
            requests.followBuildLogs("b").toString())
        assertEquals("https://coder.example.com/api/v2/workspaceagents/a/logs?follow=true&after=0",
            requests.followAgentLogs("a").toString())
        assertThrows(IllegalArgumentException::class.java) { requests.followBuildLogs("..") }
        assertThrows(IllegalArgumentException::class.java) { requests.followAgentLogs("../escape") }
    }

    @Test fun `logs by raw build id fetch the whole snapshot without a cursor`() = runBlocking {
        val urls = mutableListOf<String>()
        val builds = WorkspaceBuilds(origin) { request ->
            assertEquals("GET", request.method)
            urls.add(request.url.toString())
            """[{"id":3,"stage":"Build","log_level":"info","output":"line","created_at":"2026-10-05T10:11:12Z"}]"""
        }
        val expected = BuildLogLine(3L, "Build", "info", "line", java.time.Instant.parse("2026-10-05T10:11:12Z"))
        assertEquals(listOf(expected), builds.logs(workspaceId, 0))
        assertEquals("https://coder.example.com/api/v2/workspacebuilds/$workspaceId/logs", urls.single())
    }

    @Test fun `logs overflow decodes only from a literal boolean true`() {
        val row = JSONObject("""{"id":"00000000-0000-0000-0000-00000000000b","workspace_id":"$workspaceId",
            "status":"stopped","transition":"stop","job":{}}""")
        assertFalse(decodeWorkspaceBuild(row, workspaceId).logsOverflowed)
        val job = row.getJSONObject("job")
        job.put("logs_overflowed", true)
        assertTrue(decodeWorkspaceBuild(row, workspaceId).logsOverflowed)
        for (value in listOf(false, "true", 1, JSONObject.NULL)) {
            job.put("logs_overflowed", value)
            assertFalse(decodeWorkspaceBuild(row, workspaceId).logsOverflowed)
        }
    }

    @Test fun `build by id decodes the response workspace and rejects a mismatched build id`() = runBlocking {
        val responseWorkspace = "00000000-0000-0000-0000-00000000000f"
        val otherId = "00000000-0000-0000-0000-00000000000e"
        val row = """{"id":"$otherId","workspace_id":"$responseWorkspace","status":"failed","transition":"start",
            "template_version_id":"00000000-0000-0000-0000-00000000000c","job":{"status":"succeeded",
            "logs_overflowed":true}}"""
        assertThrows(JSONException::class.java) {
            runBlocking { WorkspaceBuilds(origin) { row }.buildById(workspaceId) }
        }
        val builds = WorkspaceBuilds(origin) { request ->
            assertEquals("GET", request.method)
            assertEquals("/api/v2/workspacebuilds/$workspaceId", request.url.encodedPath)
            row.replace("\"id\":\"$otherId\"", "\"id\":\"$workspaceId\"")
        }
        val build = builds.buildById(workspaceId)
        assertEquals(workspaceId, build.id)
        assertEquals(BuildStatus.Failed, build.status)
        assertTrue(build.logsOverflowed)
        assertEquals("00000000-0000-0000-0000-00000000000c", build.version)
    }
}
