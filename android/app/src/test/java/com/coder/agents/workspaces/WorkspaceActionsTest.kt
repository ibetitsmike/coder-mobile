package com.coder.agents.workspaces

import com.coder.agents.conversation.assertBody
import com.coder.agents.workspaces.WorkspaceAction.*
import java.time.Instant
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class WorkspaceActionsTest {
    private val requests = BuildRequests("https://coder.example.com:9443/".toHttpUrl())
    private val full = WorkspaceAccess(start = true, stop = true, update = true, siteOwner = false)
    private val build = WorkspaceBuild("build", BuildStatus.Running, "start", "version", BuildStatus.Succeeded)
    private val row = Workspace("w", "dev", "u", "tester", "t", "Linux", build)

    @Test fun `required updates replace regular starts but never remove permission to stop`() {
        val outdated = row.copy(outdated = true)
        val required = outdated.copy(requiresUpdate = true)
        assertEquals(listOf(Stop, Restart), row.actions(full))
        assertEquals(listOf(Stop, Restart, Update), outdated.actions(full))
        assertEquals(listOf(Stop, Update), required.actions(full))
        assertEquals(listOf(Stop), outdated.actions(full.copy(start = false)))
        assertTrue(outdated.actions(full.copy(stop = false)).isEmpty())
        val stopped = build.copy(status = BuildStatus.Stopped, transition = "stop")
        assertEquals(listOf(Start, Update), outdated.copy(build = stopped).actions(full.copy(stop = false)))
        assertEquals(listOf(Update), required.copy(build = stopped).actions(full))
        assertEquals(listOf(Start, Stop), row.copy(build = stopped.copy(status = BuildStatus.Canceled)).actions(full))
        assertTrue(row.copy(build = stopped.copy(version = null)).actions(full).isEmpty())
    }

    @Test fun `failed starts require cleanup permission and a failed delete never offers retry`() {
        val failed = build.copy(status = BuildStatus.Failed, jobStatus = BuildStatus.Failed)
        assertEquals(listOf(Retry), row.copy(build = failed).actions(full))
        assertTrue(row.copy(build = failed).actions(full.copy(stop = false)).isEmpty())
        val stop = row.copy(build = failed.copy(transition = "stop"))
        assertEquals(listOf(Retry), stop.actions(full.copy(start = false)))
        for (transition in listOf("delete", "unknown")) {
            assertTrue(row.copy(build = failed.copy(transition = transition), outdated = true).actions(full).isEmpty())
        }
    }

    @Test fun `no build controls for read only external or unknown states`() {
        assertTrue(row.actions(WorkspaceAccess(false, false, false, true)).isEmpty())
        for (state in listOf(BuildStatus.Deleted, BuildStatus.Canceling, BuildStatus.Unknown("unknown"))) {
            assertTrue(row.copy(build = build.copy(status = state), outdated = true).actions(full).isEmpty())
        }
        assertTrue(row.copy(build = build.copy(external = true)).actions(full).isEmpty())
        assertTrue(row.copy(deleting = true).actions(full).isEmpty())
        assertTrue(row.copy(dormant = true, templateLoaded = false).actions(full).isEmpty())
    }

    @Test fun `dormant workspaces offer activation alone and require update permission`() {
        val dormant = row.copy(build = build.copy(status = BuildStatus.Stopped), dormant = true, outdated = true)
        assertTrue(dormant.actions(full.copy(update = false)).isEmpty())
        assertEquals(listOf(Activate), dormant.actions(full.copy(start = false, stop = false)))
        assertEquals(listOf(Activate), dormant.copy(deleting = true).actions(full))
        assertEquals(listOf(Start, Update), dormant.copy(dormant = false).actions(full))
    }

    @Test fun `cancel depends on update permission and either pending job or template or site owner`() {
        val active = row.copy(build = build.copy(status = BuildStatus.Starting, jobStatus = BuildStatus.Running))
        val pending = row.copy(build = build.copy(status = BuildStatus.Pending, jobStatus = BuildStatus.Pending))
        assertEquals(listOf(Cancel), pending.actions(full))
        assertTrue(pending.actions(full.copy(update = false)).isEmpty())
        assertTrue(active.actions(full).isEmpty())
        assertEquals(listOf(Cancel), active.copy(allowsCancel = true).actions(full))
        assertEquals(listOf(Cancel), active.actions(full.copy(siteOwner = true)))
        assertTrue(active.copy(build = active.build.copy(jobStatus = null), allowsCancel = true).actions(full).isEmpty())
        for (candidate in listOf(active, pending)) {
            val cancel = requests.cancel(candidate.build)
            assertEquals("PATCH", cancel.method)
            assertEquals("/api/v2/workspacebuilds/build/cancel", cancel.url.encodedPath)
            assertEquals("expect_status=${candidate.build.jobStatus?.wire}", cancel.url.query)
            cancel.assertBody("")
        }
        assertThrows(IllegalArgumentException::class.java) { requests.cancel(build) }
    }

    @Test fun `mutations match the dashboard stop start and version change bodies`() {
        val start = requests.start(row, "version", false)
        assertEquals("POST", start.method)
        assertEquals("/api/v2/workspaces/w/builds", start.url.encodedPath)
        start.assertBody("""{"transition":"start","template_version_id":"version","reason":"dashboard"}""")
        requests.stop(row).assertBody("""{"transition":"stop"}""")
        requests.start(row, "new", true).assertBody("""{"transition":"start","template_version_id":"new","rich_parameter_values":[]}""")
        val evaluate = requests.evaluate(row, "v")
        assertEquals("/api/v2/templateversions/v/dynamic-parameters/evaluate", evaluate.url.encodedPath)
        evaluate.assertBody("""{"owner_id":"u","id":1,"inputs":{}}""")
        val permission = requests.access(row)
        assertEquals("/api/v2/authcheck", permission.url.encodedPath)
        val target = """{"resource_type":"workspace","resource_id":"w","owner_id":"u"}"""
        permission.assertBody("""{"checks":{"start":{"object":$target,"action":"start"},
            "stop":{"object":$target,"action":"stop"},"update":{"object":$target,"action":"update"},
            "read":{"object":$target,"action":"read"},"share":{"object":$target,"action":"share"},
            "deleteFailedWorkspace":{"object":{"resource_type":"template","resource_id":"t"},"action":"update"}}}""")
    }

    @Test fun `delete posts the transition with the orphan choice`() {
        val delete = requests.delete(row, false)
        assertEquals("POST", delete.method)
        assertEquals("/api/v2/workspaces/w/builds", delete.url.encodedPath)
        delete.assertBody("""{"transition":"delete","orphan":false}""")
        requests.delete(row, true).assertBody("""{"transition":"delete","orphan":true}""")
    }

    @Test fun `delete waits for active builds and only a failed or canceled build can orphan`() {
        val admin = full.copy(orphan = true)
        for (state in listOf(BuildStatus.Pending, BuildStatus.Starting, BuildStatus.Stopping, BuildStatus.Canceling, BuildStatus.Deleting,
            BuildStatus.Deleted, BuildStatus.Unknown("unknown"))) {
            assertFalse(state.wire, row.copy(build = build.copy(status = state), dormant = true).canDelete)
        }
        for (state in listOf(BuildStatus.Running, BuildStatus.Stopped, BuildStatus.Failed, BuildStatus.Canceled)) {
            val workspace = row.copy(build = build.copy(status = state))
            assertTrue(state.wire, workspace.canDelete)
            assertEquals(state.wire, state == BuildStatus.Failed || state == BuildStatus.Canceled, workspace.canOrphan(admin))
            assertFalse(state.wire, workspace.canOrphan(full))
            assertFalse(state.wire, workspace.canOrphan(null))
        }
    }

    @Test fun `extend puts the iso deadline on the workspace extend path`() {
        val request = requests.extend("w", Instant.parse("2026-01-01T19:00:00Z"))
        assertEquals("PUT", request.method)
        assertEquals("/api/v2/workspaces/w/extend", request.url.encodedPath)
        request.assertBody("""{"deadline":"2026-01-01T19:00:00Z"}""")
    }

    @Test fun `favorite sends an empty put or delete on the workspace favorite path`() {
        for ((on, method) in listOf(true to "PUT", false to "DELETE")) {
            val request = requests.favorite(row, on)
            assertEquals(method, request.method)
            assertEquals("/api/v2/workspaces/w/favorite", request.url.encodedPath)
            request.assertBody("")
        }
    }

    @Test fun `build log requests omit the cursor for a snapshot and append the int64 cursor after`() {
        assertEquals("https://coder.example.com:9443/api/v2/workspacebuilds/build/logs", requests.logs(build.id).toString())
        assertNull(requests.logs(build.id).query)
        assertEquals("after=9007199254740993", requests.logs(build.id, 9007199254740993L).query)
        assertThrows(IllegalArgumentException::class.java) { requests.logs(build.id, -1) }
    }

    @Test fun `all links stay on the active deployment and cannot change the resource path`() {
        assertEquals("/templates", requests.templates().encodedPath)
        assertEquals("https://coder.example.com:9443/@tester/dev", requests.dashboard(row).toString())
        val parameters = requests.dashboard(row.copy(name = "dev box"), "new")
        assertEquals("/@tester/dev%20box/settings/parameters", parameters.encodedPath)
        assertEquals("templateVersionId=new", parameters.query)
        for (value in listOf(".", "..", "other/chat", "x?query", "x#fragment", "")) {
            assertThrows(IllegalArgumentException::class.java) { requests.dashboard(row.copy(name = value)) }
            assertThrows(IllegalArgumentException::class.java) { requests.stop(row.copy(id = value)) }
            assertThrows(IllegalArgumentException::class.java) { requests.start(row, value, false) }
            assertThrows(IllegalArgumentException::class.java) { requests.logs(value) }
        }
    }
}
