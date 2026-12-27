package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.conversation.unknownMedia
import com.coder.agents.files.FileChanged
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileEntry
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileKind
import com.coder.agents.files.FileNotSaved
import com.coder.agents.files.FileTransfer
import com.coder.agents.files.Transfers
import com.coder.agents.files.TransferBlock
import java.io.IOException
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceFileTransferTest {
    private fun file() = WorkspaceFile(
        "/work/file.txt".encodeUtf8(),
        FileEntry("file.txt".encodeUtf8(), FileKind.File, link = false, size = 0, modified = 0),
        { _, _ -> byteArrayOf() },
    )

    private fun failure(message: Int) = FilePreview(
        failure = AttachmentFailure(image = false, expired = false, message = message),
    )

    @Test fun `block reasons name the workspace deployment and template`() {
        assertEquals(R.string.files_transfer_blocked_agent, transferBlockMessage(TransferBlock.Agent))
        assertEquals(R.string.files_transfer_blocked_deployment, transferBlockMessage(TransferBlock.Deployment))
        assertEquals(R.string.files_transfer_blocked_template, transferBlockMessage(TransferBlock.Template))
    }

    @Test fun `transfer failures use the viewer and download reasons`() {
        assertEquals(R.string.files_transfer_changed, transferFailureMessage(FileChanged()))
        assertEquals(R.string.files_transfer_not_saved, transferFailureMessage(FileNotSaved(IOException("disk"))))
        assertEquals(R.string.files_file_gone, transferFailureMessage(FileFailure(FileEnd.Gone, "detail")))
        assertEquals(R.string.files_file_denied, transferFailureMessage(FileFailure(FileEnd.Denied, "detail")))
        assertEquals(R.string.files_transfer_stopped, transferFailureMessage(FileFailure(FileEnd.Failed, "detail")))
        assertEquals(R.string.files_transfer_stopped, transferFailureMessage(IOException("failed")))
    }

    @Test fun `workspace actions show while loading too large and without a preview`() {
        val file = file()
        assertTrue(workspaceFileActionsVisible(file, null))
        assertTrue(workspaceFileActionsVisible(file, failure(R.string.files_file_too_large)))
        assertTrue(workspaceFileActionsVisible(file, FilePreview(bytes = byteArrayOf(1, 0, 2))))
    }

    @Test fun `workspace actions hide gone and denied files`() {
        val file = file()
        assertFalse(workspaceFileActionsVisible(file, failure(R.string.files_file_gone)))
        assertFalse(workspaceFileActionsVisible(file, failure(R.string.files_file_denied)))
    }

    @Test fun `workspace action policy hides blocked and disables unknown or running transfers`() {
        val file = file()
        assertFalse(workspaceFileActionsShown(file, null, Transfers.Blocked(TransferBlock.Agent)))
        assertTrue(workspaceFileActionsShown(file, null, Transfers.Allowed))
        assertFalse(workspaceFileActionsEnabled(null, null))
        assertFalse(workspaceFileActionsEnabled(Transfers.Blocked(TransferBlock.Deployment), null))
        assertTrue(workspaceFileActionsEnabled(Transfers.Allowed, null))
        val running = FileTransfer("file.txt", "workspace", "agent", share = false)
        assertFalse(workspaceFileActionsEnabled(Transfers.Allowed, running))
        running.finish(null)
        assertTrue(workspaceFileActionsEnabled(Transfers.Allowed, running))
    }

    @Test fun `share type falls back when there is no preview`() {
        assertEquals("text/plain", workspaceShareMedia("text/plain", FilePreview(text = "hello")))
        assertEquals("image/png", workspaceShareMedia("image/png", null))
        assertEquals(unknownMedia, workspaceShareMedia("text/plain", FilePreview(bytes = byteArrayOf(1, 0, 2))))
        assertEquals(unknownMedia, workspaceShareMedia("image/png", failure(R.string.files_file_too_large)))
    }
}
