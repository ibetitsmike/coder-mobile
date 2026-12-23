package com.coder.agents.alerts

import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BuildAlertsTest {
    private val alerts = BuildAlerts("owner")
    private val build = WorkspaceBuild("build", BuildStatus.Starting, "start", "v", BuildStatus.Running)
    private val starting = Workspace("ws", "dev", "owner", "demo", "t", "Linux", build)
    private val failed = starting.copy(build = build.copy(status = BuildStatus.Failed, jobStatus = BuildStatus.Failed, error = "Build failed"))

    @Test fun `initial failures and unrelated polls do not notify or lose previous observations`() {
        assertTrue(alerts.changes(listOf(starting, failed.copy(id = "other"))).isEmpty())
        assertTrue(alerts.changes(listOf(failed.copy(id = "other"))).isEmpty())
        assertEquals(listOf(failed), alerts.changes(listOf(failed)))
        assertTrue(alerts.changes(listOf(failed)).isEmpty())
        val replacement = failed.copy(build = failed.build.copy(id = "new"))
        assertEquals(listOf(replacement), alerts.changes(listOf(replacement)))
        assertEquals(listOf(starting), alerts.changes(listOf(starting)))
        assertTrue(alerts.changes(listOf(starting.copy(build = build.copy(status = BuildStatus.Running)))).isEmpty())
    }

    @Test fun `an older answer from another window neither clears a failure nor repeats it`() {
        val next = failed.copy(build = failed.build.copy(id = "next", number = 2))
        assertTrue(alerts.changes(listOf(starting)).isEmpty())
        assertEquals(listOf(failed), alerts.changes(listOf(failed)))
        assertTrue(alerts.changes(listOf(starting)).isEmpty())
        assertTrue(alerts.changes(listOf(failed)).isEmpty())
        assertEquals(listOf(next), alerts.changes(listOf(next)))
        assertTrue(alerts.changes(listOf(failed)).isEmpty())
        assertTrue(alerts.changes(listOf(next)).isEmpty())
    }

    @Test fun `shared rows do not count and a transfer removes an existing alert`() {
        val shared = failed.copy(ownerId = "other")
        assertTrue(alerts.changes(listOf(shared)).isEmpty())
        assertTrue(alerts.changes(listOf(starting)).isEmpty())
        assertEquals(listOf(failed), alerts.changes(listOf(failed)))
        assertEquals(listOf(shared), alerts.changes(listOf(shared)))
        assertTrue(alerts.changes(listOf(shared)).isEmpty())
    }
}
