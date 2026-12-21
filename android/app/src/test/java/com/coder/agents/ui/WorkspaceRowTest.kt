package com.coder.agents.ui

import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceRowTest {
    private fun workspace(status: String, initiator: String? = "user", created: Instant? = null,
        lastUsed: Instant? = null, ownerId: String = "user", error: String? = null) = Workspace(
        id = "w", name = "ws", ownerId = ownerId, ownerName = "owner", templateId = "t", template = "template",
        build = WorkspaceBuild(id = "b", status = status, transition = "start", version = null, jobStatus = null,
            error = error, initiator = initiator, created = created), lastUsed = lastUsed)

    @Test fun `per second clock covers only a build under a minute old`() {
        val created = Instant.EPOCH
        assertTrue(startupClockWindow(created, created.plusSeconds(59)))
        assertFalse(startupClockWindow(created, created.plusSeconds(60)))
        assertTrue(startupClockWindow(created, created.minusSeconds(59)))
        assertFalse(startupClockWindow(created, created.minusSeconds(60)))
    }

    @Test fun `only the displayed timestamp changes the fade target`() {
        val start = Instant.EPOCH
        val later = start.plusSeconds(30)
        val building = workspace("starting", created = start)
        val row = building.rowData("user", null)
        assertEquals(start, row.subtitleDate)
        assertEquals(row, building.copy(lastUsed = later).rowData("user", null))
        assertNotEquals(row, workspace("starting", created = later).rowData("user", null))
        assertEquals(later, building.copy(lastUsed = later).rowData("other", null).subtitleDate)
        assertEquals(later, workspace("starting", lastUsed = later).rowData("user", null).subtitleDate)
        assertNull(workspace("failed", lastUsed = later).rowData("user", null).subtitleDate)
    }

    @Test fun `seconds clock only applies to the initiating user's own starting build`() {
        assertTrue(workspace("starting", created = Instant.EPOCH).rowData("user", null).starting)
        assertFalse(workspace("starting", created = Instant.EPOCH, initiator = "someone").rowData("user", null).starting)
        assertFalse(workspace("starting", created = Instant.EPOCH, initiator = null).rowData("user", null).starting)
        assertFalse(workspace("running", created = Instant.EPOCH).rowData("user", null).starting)
    }

    @Test fun `row data keeps owner naming, error and template label sources`() {
        val row = workspace("starting", created = Instant.EPOCH).rowData("user", null)
        assertEquals("ws", row.name)
        assertEquals("owner/ws", workspace("starting", ownerId = "someone").rowData("user", null).name)
        assertEquals("template", row.template)
        assertEquals("boom", workspace("failed", error = "boom").rowData("user", null).buildError)
        assertNull(workspace("failed").rowData("user", null).buildError)
    }
}
