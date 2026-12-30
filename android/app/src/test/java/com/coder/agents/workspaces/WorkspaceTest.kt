package com.coder.agents.workspaces

import java.time.Instant
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkspaceTest {
    private val sample = """{
        "id":"w", "owner_id":"me", "owner_name":"demo", "name":"dev", "template_id":"template",
        "template_name":"linux", "template_display_name":" ", "outdated":true, "automatic_updates":"always",
        "last_used_at":"2026-12-01T03:00:00+02:00", "template_allow_user_cancel_workspace_jobs":true,
        "latest_build":{"workspace_id":"w", "id":"b", "template_version_id":"v", "initiator_id":"me",
        "status":"failed", "transition":"start", "created_at":"not-a-time", "job":{"status":"failed","error":"Build refused"}}
    }"""

    @Test fun `shared owner fixture keeps the server order and total`() {
        val body = requireNotNull(javaClass.getResourceAsStream("/workspaces-owner-me/captured-local.json"))
            .bufferedReader().use { it.readText() }
        val page = decodeWorkspacePage(body)
        assertEquals(15, page.total)
        assertEquals(15, page.rows.distinctBy { it.id }.size)
        assertEquals(List(5) { BuildStatus.Running } + List(10) { BuildStatus.Stopped }, page.rows.map { it.build.status })
        assertTrue(page.rows.all { it.lastUsed != null && !it.build.active && it.build.jobStatus == BuildStatus.Succeeded })
    }

    @Test fun `visible error and update policy come from the current template and build`() {
        val page = decodeWorkspacePage("""{"workspaces":[$sample],"count":31}""")
        assertEquals(31, page.total)
        val workspace = page.rows.single()
        assertEquals("linux", workspace.template)
        assertEquals(Instant.parse("2026-12-01T01:00:00Z"), workspace.lastUsed)
        assertTrue(workspace.outdated && workspace.requiresUpdate && workspace.allowsCancel)
        assertNull(workspace.build.created)
        assertEquals("Build refused", workspace.build.error)
        assertFalse(workspace.dormant || workspace.deleting)
        val row = JSONObject(sample).put("template_display_name", "Linux dev").put("outdated", false)
            .put("dormant_at", "2026-12-02T00:00:00Z").put("deleting_at", JSONObject.NULL)
        row.getJSONObject("latest_build").put("status", "future").put("has_external_agent", true)
        val other = decodeWorkspace(row)
        assertEquals(BuildStatus.Unknown("future"), other.build.status)
        assertFalse(other.build.active || other.requiresUpdate)
        assertEquals("Linux dev", other.template)
        assertTrue(other.dormant && !other.deleting && other.build.external)
    }

    @Test fun `a required active version blocks restart but keeps update available with full access`() {
        val access = WorkspaceAccess(start = true, stop = true, update = true, siteOwner = false)
        val required = JSONObject(sample)
        required.remove("automatic_updates")
        required.put("template_require_active_version", true).put("template_active_version_id", "v2")
        required.getJSONObject("latest_build").put("status", "running")
        val workspace = decodeWorkspace(required)
        assertTrue(workspace.requiresUpdate)
        assertEquals(listOf(WorkspaceAction.Stop, WorkspaceAction.Update), workspace.actions(access))
        val optional = JSONObject(sample)
        optional.remove("automatic_updates")
        optional.put("template_active_version_id", "v2")
        optional.getJSONObject("latest_build").put("status", "running")
        val other = decodeWorkspace(optional)
        assertFalse(other.requiresUpdate)
        assertEquals(listOf(WorkspaceAction.Stop, WorkspaceAction.Restart, WorkspaceAction.Update), other.actions(access))
    }

    @Test fun `all five active build statuses request fast refresh`() {
        val build = decodeWorkspace(JSONObject(sample)).build
        for (phase in listOf(BuildStatus.Pending, BuildStatus.Starting, BuildStatus.Stopping, BuildStatus.Deleting, BuildStatus.Canceling)) {
            assertTrue(phase.wire, build.copy(status = phase).active)
        }
        for (phase in listOf(BuildStatus.Running, BuildStatus.Stopped, BuildStatus.Failed, BuildStatus.Deleted, BuildStatus.Canceled)) {
            assertFalse(phase.wire, build.copy(status = phase).active)
        }
    }

    @Test fun `template icon keeps paths and urls and drops missing null blank and non strings`() {
        fun icon(value: Any?) = decodeWorkspace(JSONObject(sample).put("template_icon", value)).templateIcon
        assertEquals("/icon/aws.svg?whiteWithColor", icon("/icon/aws.svg?whiteWithColor"))
        assertEquals("https://example.com/icon.png", icon("https://example.com/icon.png"))
        assertNull(decodeWorkspace(JSONObject(sample)).templateIcon)
        assertNull(icon(JSONObject.NULL))
        assertNull(icon("   "))
        assertNull(icon(7))
    }

    @Test fun `agents health version name and deadline arrive with the workspace`() {
        val body = requireNotNull(javaClass.getResourceAsStream("/workspace-detail/captured-local.json"))
            .bufferedReader().use { it.readText() }
        val workspace = decodeWorkspace(JSONObject(body))
        assertTrue(workspace.health.healthy && workspace.health.failingAgents.isEmpty())
        assertEquals(listOf("main"), workspace.agents.map { it.name })
        assertEquals("version-28", workspace.build.versionName)
        assertNull(workspace.build.deadline)
        val agent = workspace.agents.single()
        assertEquals("connected", agent.status)
        assertEquals("ready", agent.lifecycle)
        assertTrue(agent.health.healthy)
        assertNull(agent.parentId)
    }

    @Test fun `a malformed agent is skipped without dropping the workspace`() {
        val row = JSONObject(sample)
        val latest = row.getJSONObject("latest_build")
        latest.put("template_version_name", "v1").put(
            "deadline", "2026-02-01T19:50:00.001190Z")
        val resource = JSONObject().put("agents", org.json.JSONArray()
            .put(JSONObject().put("id", "agent-one").put("name", "main")
                .put("status", "connected").put("lifecycle_state", "ready")
                .put("health", JSONObject().put("healthy", false).put("reason", "sleepy"))
                .put("display_apps", org.json.JSONArray().put("vscode"))
                .put("apps", org.json.JSONArray().put(JSONObject()
                    .put("id", "app-one").put("slug", "code").put("health", "healthy"))))
            .put("not even json"))
        latest.put("resources", org.json.JSONArray().put(resource))
        val workspace = decodeWorkspace(row)
        assertEquals(1, workspace.agents.size)
        val agent = workspace.agents.single()
        assertEquals("main", agent.name)
        assertFalse(agent.health.healthy)
        assertEquals("sleepy", agent.health.reason)
        assertEquals(listOf("vscode"), agent.displayApps)
        assertEquals("code", agent.apps.single().slug)
        assertEquals("v1", workspace.build.versionName)
        assertEquals(Instant.parse("2026-02-01T19:50:00.001190Z"), workspace.build.deadline)
    }

    @Test fun `an unknown agent status or lifecycle stays raw and reads as disconnected`() {
        val row = JSONObject(sample)
        val latest = row.getJSONObject("latest_build")
        val agent = JSONObject().put("id", "agent-one").put("name", "main")
            .put("status", "hologram").put("lifecycle_state", "dreaming")
        latest.put("resources", org.json.JSONArray().put(JSONObject().put("agents", org.json.JSONArray().put(agent))))
        val decoded = decodeWorkspace(row).agents.single()
        assertEquals("hologram", decoded.status)
        assertEquals(AgentState.Disconnected, decoded.state())
        val stale = decoded.copy(status = "connected", lifecycle = "starting")
        assertEquals(AgentState.Starting, stale.state())
        assertEquals(AgentState.Ready, stale.copy(lifecycle = "ready").state())
        assertEquals(AgentState.Stopped, stale.copy(lifecycle = "off").state())
        assertEquals(AgentState.Timeout, decoded.copy(status = "timeout").state())
    }

    @Test fun `favorite decodes and defaults to off`() {
        assertTrue(decodeWorkspace(JSONObject(sample).put("favorite", true)).favorite)
        assertFalse(decodeWorkspace(JSONObject(sample)).favorite)
    }

    @Test fun `times outside the JavaScript date range are absent`() {
        for (stamp in listOf("+900000000-01-01T00:00:00Z", "-900000000-01-01T00:00:00Z")) {
            val row = JSONObject(sample).put("last_used_at", stamp).put("dormant_at", stamp)
            val latest = row.getJSONObject("latest_build")
            latest.put("deadline", stamp).put("max_deadline", stamp).put("updated_at", stamp)
            val workspace = decodeWorkspace(row)
            assertNull(workspace.build.deadline)
            assertNull(workspace.build.maxDeadline)
            assertNull(workspace.build.updated)
            assertNull(workspace.lastUsed)
            assertNull(workspace.dormantAt)
        }
        assertNull(decodeWorkspace(JSONObject(sample).put("last_used_at", " ")).lastUsed)
    }

    @Test fun `invalid identities or a build for another workspace cannot enter the action list`() {
        for (id in listOf("..", "one,two", "a/b", "", JSONObject.NULL, 123)) {
            assertThrows(JSONException::class.java) { decodeWorkspace(JSONObject(sample).put("owner_id", id)) }
        }
        val row = JSONObject(sample)
        row.getJSONObject("latest_build").put("workspace_id", "other")
        assertThrows(JSONException::class.java) { decodeWorkspace(row) }
        assertThrows(JSONException::class.java) { decodeWorkspacePage("""{"workspaces":[], "count":-1}""") }
    }
}
