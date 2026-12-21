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
        assertEquals(List(5) { "running" } + List(10) { "stopped" }, page.rows.map { it.build.status })
        assertTrue(page.rows.all { it.lastUsed != null && !it.build.active && it.build.jobStatus == "succeeded" })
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
        assertEquals("future", other.build.status)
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
        for (phase in listOf("pending", "starting", "stopping", "deleting", "canceling")) {
            assertTrue(phase, build.copy(status = phase).active)
        }
        for (phase in listOf("running", "stopped", "failed", "deleted", "canceled")) {
            assertFalse(phase, build.copy(status = phase).active)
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
