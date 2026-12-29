package com.coder.agents.alerts

import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAccess
import com.coder.agents.workspaces.WorkspaceBuild
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundChecksRetryTest {
    private val allowed = WorkspaceAccess(start = true, stop = true, update = false, siteOwner = false)
    private val denied = WorkspaceAccess(start = false, stop = false, update = false, siteOwner = false)

    private fun row(id: String) = Workspace(id, id, "owner", "Owner", "template", "Linux",
        WorkspaceBuild("build-$id", BuildStatus.Failed, "start", "version", BuildStatus.Failed))

    @Test fun `retry requires start and stop access`() = runBlocking {
        val rows = listOf(row("allowed"), row("denied"))
        val retries = retryableBuildIds(rows) { candidate ->
            if (candidate.id == "allowed") allowed else denied
        }
        assertEquals(setOf("build-allowed"), retries)
    }

    @Test fun `a failed access read does not stop later reads`() = runBlocking {
        val rows = listOf(row("failed"), row("allowed"))
        val retries = retryableBuildIds(rows) { candidate ->
            if (candidate.id == "failed") throw IllegalStateException("read failed")
            allowed
        }
        assertEquals(setOf("build-allowed"), retries)
    }

    @Test fun `at most three access reads are made`() = runBlocking {
        val rows = (1..5).map { row("build$it") }
        val reads = mutableListOf<String>()
        val retries = retryableBuildIds(rows) { candidate ->
            reads += candidate.id
            denied
        }
        assertEquals(rows.take(3).map { it.id }, reads)
        assertTrue(retries.isEmpty())
    }

    @Test fun `a cancelled access read is passed on`() {
        assertThrows(CancellationException::class.java) {
            runBlocking {
                retryableBuildIds(listOf(row("cancelled"))) { throw CancellationException() }
            }
        }
    }
}
