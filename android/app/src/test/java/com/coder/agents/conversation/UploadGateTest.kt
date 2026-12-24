package com.coder.agents.conversation

import com.coder.agents.workspaces.BuildStatus
import org.junit.Assert.*
import org.junit.Test

class UploadGateTest {
    private fun workspace(status: BuildStatus, transition: String = "start", vararg agents: String) = BoundWorkspace("dev", status = status,
        transition = transition, templateVersion = "v",
        agents = agents.withIndex().associate { (index, state) -> "a$index" to BoundAgent("a$index", "main", state == "connected", false, state) },
        connectedRoot = "connected" in agents)

    @Test fun `the gate follows the build and then the agent`() {
        fun gate(workspace: BoundWorkspace, starting: Boolean = false) = workspace.uploadGate("a0", starting)
        assertEquals(UploadGate.Stopped, gate(workspace(BuildStatus.Stopped, "stop")))
        assertEquals(UploadGate.Starting, gate(workspace(BuildStatus.Stopped, "stop"), starting = true))
        assertEquals(UploadGate.Stopped, gate(workspace(BuildStatus.Failed)))
        assertEquals(UploadGate.Starting, gate(workspace(BuildStatus.Pending)))
        assertEquals(UploadGate.Starting, gate(workspace(BuildStatus.Starting)))
        assertEquals(UploadGate.Starting, gate(workspace(BuildStatus.Running)))
        assertEquals(UploadGate.Starting, gate(workspace(BuildStatus.Running, "start", "connecting")))
        assertEquals(UploadGate.Connected, gate(workspace(BuildStatus.Running, "start", "connected")))
        assertEquals(UploadGate.Closed, gate(workspace(BuildStatus.Running, "start", "timeout")))
        assertEquals(UploadGate.Closed, gate(workspace(BuildStatus.Failed, "stop")))
        for (status in listOf(BuildStatus.Stopping, BuildStatus.Pending)) assertEquals(UploadGate.Closed, gate(workspace(status, "stop")))
        assertEquals(UploadGate.Closed, gate(workspace(BuildStatus.Deleted, "delete")))
    }

    @Test fun `only files for the workspace wait and go when it connects`() {
        val zip = DraftFile(TestFile("application/zip"), FileInfo("a.zip", "application/zip"), issue = UploadIssue.NoWorkspace)
        val failed = DraftFile(TestFile("application/zip"), FileInfo("b.zip", "application/zip"), issue = UploadIssue.Disconnected)
        val text = DraftFile(TestFile("text/plain"), FileInfo("c.txt", "text/plain"))
        val draft = ComposerDraft(files = listOf(zip, failed, text))
        assertTrue(draft.waitsFor(UploadGate.Stopped))
        assertFalse(draft.waitsFor(UploadGate.Connected))
        assertFalse(draft.copy(files = listOf(failed, text)).waitsFor(UploadGate.Stopped))
        val starting = draft.passed(UploadGate.Starting) { error("not yet") }
        assertEquals(listOf(true, false, false), starting.files.map { it.deferred })
        assertNull(starting.files.first().issue)
        assertSame(failed, starting.files[1])
        val stopped = starting.passed(UploadGate.Stopped) { error("not yet") }
        assertEquals(zip, stopped.files.first())
        val open = starting.passed(UploadGate.Connected) { DraftFile(it.source, it.info) }
        assertEquals(listOf(true, false, true), open.files.map { it.uploading })
    }

    @Test fun `a file from a saved draft can be removed through an equal copy`() {
        fun saved() = DraftFile(null, FileInfo("a.zip", "application/zip"), UploadedFile.Workspace("/a.zip", "a.zip", 7, "application/zip", "w"))
        val source = TestFile("text/plain")
        val draft = ComposerDraft(files = listOf(saved(), DraftFile(source)))
        assertEquals(1, draft.replace(saved(), null).files.size)
        assertEquals(listOf(saved()), draft.replace(DraftFile(source, FileInfo("b", "text/plain")), null).files)
        assertEquals(draft, draft.replace(DraftFile(TestFile("text/plain")), null))
    }

    @Test fun `a deferred file counts as moving once its bytes leave`() {
        val source = object : LocalFile {
            override var sent = 0L
            override fun describe() = FileInfo("a.zip", "application/zip")
            override fun open() = "zip".byteInputStream()
        }
        val file = DraftFile(source, source.describe(), deferred = true)
        assertFalse(file.moving)
        source.sent = 1
        assertTrue(file.moving)
        assertFalse(file.copy(issue = UploadIssue.Disconnected).moving)
        assertTrue(DraftFile(source, source.describe()).moving)
        assertFalse(DraftFile(source, FileInfo("a.txt", "text/plain")).moving)
    }
}
