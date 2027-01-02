package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class WorkspaceRowTest {
    private fun workspace(status: BuildStatus, initiator: String? = "user", created: Instant? = null,
        lastUsed: Instant? = null, ownerId: String = "user", error: String? = null) = Workspace(
        id = "w", name = "ws", ownerId = ownerId, ownerName = "owner", templateId = "t", template = "template",
        build = WorkspaceBuild(id = "b", status = status, transition = "start", version = null, jobStatus = null,
            error = error, initiator = initiator, created = created), lastUsed = lastUsed)

    @Test fun `a start has a time only for the user who started it`() {
        val start = Instant.EPOCH
        assertEquals(start, workspace(BuildStatus.Starting, created = start).rowData("user", null).started)
        assertNull(workspace(BuildStatus.Starting, created = start, initiator = "someone").rowData("user", null).started)
        assertNull(workspace(BuildStatus.Starting, created = start, initiator = null).rowData("user", null).started)
        assertNull(workspace(BuildStatus.Running, created = start).rowData("user", null).started)
    }

    @Test fun `dormant comes before outdated`() {
        val row = workspace(BuildStatus.Stopped)
        assertNull(row.rowData("user", null).note)
        assertEquals(R.string.ws_filter_outdated, row.copy(outdated = true).rowData("user", null).note)
        assertEquals(R.string.ws_dormant, row.copy(outdated = true, dormant = true).rowData("user", null).note)
    }

    @Test fun `stale starting workspace is not live`() {
        val workspace = workspace(BuildStatus.Starting, created = Instant.EPOCH)
        assertNotNull(workspace.rowData("user", null).started)
        assertNull(workspace.rowData("user", null, stale = true).started)
    }

    @Test fun `row data keeps owner naming, error and template label sources`() {
        val row = workspace(BuildStatus.Starting, created = Instant.EPOCH).rowData("user", null)
        assertEquals("ws", row.name)
        assertEquals("owner/ws", workspace(BuildStatus.Starting, ownerId = "someone").rowData("user", null).name)
        assertEquals("template", row.template)
        assertEquals("boom", workspace(BuildStatus.Failed, error = "boom").rowData("user", null).buildError)
        assertNull(workspace(BuildStatus.Failed).rowData("user", null).buildError)
    }
}
