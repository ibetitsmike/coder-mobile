package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileEntry
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileKind
import com.coder.agents.files.FilesUnavailable
import com.coder.agents.workspaces.WorkspaceAgent
import java.io.IOException
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FilesScreenTest {
    @Test fun `files message names a missing tool or shell`() {
        val tool = filesMessage(FilesUnavailable("stat"))
        assertEquals(R.string.files_unavailable_tool, tool.resource)
        assertEquals("stat", tool.tool)
        assertNull(tool.text)

        val shell = filesMessage(FilesUnavailable(null))
        assertEquals(R.string.files_unavailable_shell, shell.resource)
        assertNull(shell.tool)
    }

    @Test fun `files message chooses folder and detail failures`() {
        assertEquals(R.string.files_folder_gone, filesMessage(FileFailure(FileEnd.Gone, "detail")).resource)
        assertEquals(R.string.files_folder_denied, filesMessage(FileFailure(FileEnd.Denied, "detail")).resource)
        for (end in FileEnd.entries.filterNot { it == FileEnd.Gone || it == FileEnd.Denied }) {
            val detail = filesMessage(FileFailure(end, "detail"))
            assertEquals("detail", detail.text)
            assertNull(filesMessage(FileFailure(end, "")).text)
            assertEquals(R.string.chat_load_failed, filesMessage(FileFailure(end, "")).resource)
        }
    }

    @Test fun `files message uses HTTP detail and the general failure`() {
        assertEquals("API detail", filesMessage(HttpFailure(500, apiMessage = "API detail")).text)
        assertEquals(R.string.files_unreachable, filesMessage(HttpFailure(500)).resource)
        assertEquals(R.string.files_unreachable, filesMessage(IOException("failed")).resource)
        assertEquals(R.string.chat_load_failed, filesMessage(FileFailure(FileEnd.Failed, "")).resource)
    }

    @Test fun `file names replace control characters`() {
        assertEquals("one�two�three�four�five�six�seven�eight",
            fileNameText("one\ntwo\rthree\tfour\u0001five\u007fsix\u2028seven\u2029eight"))
        assertEquals("\uFFFD".repeat(9), fileNameText("\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069"))
        assertEquals("snowman ☃", fileNameText("snowman ☃"))
    }

    @Test fun `search result paths include the folder and relative name`() {
        val entry = FileEntry("nested/result.txt".encodeUtf8(), FileKind.File, link = false, size = 0, modified = 0)
        assertEquals("/work/app/nested/result.txt".encodeUtf8(),
            workspaceFilePath("/work/app".encodeUtf8(), entry))
    }

    @Test fun `only files and folders have clickable entries`() {
        fun entry(kind: FileKind) = FileEntry("name".encodeUtf8(), kind, link = false, size = 0, modified = 0)
        assertTrue(filesEntryClickable(entry(FileKind.Folder)))
        assertTrue(filesEntryClickable(entry(FileKind.File)))
        assertFalse(filesEntryClickable(entry(FileKind.Other)))
    }

    @Test fun `files agent row needs an available connected top level agent`() {
        fun agent(status: String = "connected", parentId: String? = null) = WorkspaceAgent(
            id = "agent", name = "Agent", status = status, lifecycle = "running", parentId = parentId,
        )
        assertTrue(filesRowVisible(true, agent()))
        assertFalse(filesRowVisible(false, agent()))
        assertFalse(filesRowVisible(true, agent(status = "stopped")))
        assertFalse(filesRowVisible(true, agent(parentId = "parent")))
        assertTrue(filesRowVisible(true, agent().copy(operatingSystem = "windows")))
    }
}
