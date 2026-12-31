package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.files.ChangeUnknown
import com.coder.agents.files.Content
import com.coder.agents.files.DeleteQuestion
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileEntry
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileKind
import com.coder.agents.files.FilesUnavailable
import com.coder.agents.files.fileNameText
import com.coder.agents.workspaces.WorkspaceAgent
import java.io.IOException
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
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

    @Test fun `file change messages cover every failure kind`() {
        val expected = mapOf(
            FileEnd.Home to R.string.files_delete_home,
            FileEnd.Mount to R.string.files_delete_mount,
            FileEnd.Moved to R.string.files_delete_moved,
            FileEnd.Gone to R.string.files_delete_gone,
            FileEnd.Denied to R.string.files_delete_denied,
            FileEnd.Exists to R.string.files_delete_exists,
            FileEnd.Name to R.string.files_delete_name,
        )
        for ((ending, resource) in expected) {
            assertEquals(resource, fileChangeMessage(FileFailure(ending, ""), "old").resource)
        }
        assertEquals("old", fileChangeMessage(FileFailure(FileEnd.Gone, ""), "old").name)
        assertEquals("old", fileChangeMessage(FileFailure(FileEnd.Exists, ""), "old").name)
        assertEquals("detail", fileChangeMessage(FileFailure(FileEnd.Failed, "detail")).text)
        assertEquals(R.string.files_delete_failed,
            fileChangeMessage(FileFailure(FileEnd.Failed, "")).resource)
        assertEquals(FilesMessage(R.string.files_delete_partial, detail = "detail"),
            fileChangeMessage(FileFailure(FileEnd.Failed, "detail"), "old", all = true))
        assertEquals(FilesMessage(R.string.files_delete_partial),
            fileChangeMessage(FileFailure(FileEnd.Failed, ""), "old", all = true))
        assertEquals(R.string.files_delete_unknown,
            fileChangeMessage(ChangeUnknown(IOException("lost"))).resource)
        assertEquals(R.string.files_unreachable, fileChangeMessage(IOException("lost")).resource)
        assertEquals(R.string.files_delete_failed, fileChangeMessage(IllegalStateException()).resource)
    }

    @Test fun `folder deletion messages cover count states`() {
        fun question(content: Content, kind: FileKind = FileKind.Folder, link: Boolean = false) =
            DeleteQuestion("/work/app".encodeUtf8(), "folder".encodeUtf8(), kind, link).also {
                it.content = content
            }

        assertEquals(R.string.files_delete_counting,
            fileDeleteContentMessage(question(Content.Counting), "folder").resource)
        assertEquals(R.string.files_delete_empty,
            fileDeleteContentMessage(question(Content.Counted(0, false)), "folder").resource)
        assertEquals(R.string.files_delete_one,
            fileDeleteContentMessage(question(Content.Counted(1, false)), "folder").resource)
        val many = fileDeleteContentMessage(question(Content.Counted(2, false)), "folder")
        assertEquals(R.string.files_delete_many, many.resource)
        assertEquals(2, many.count)
        assertEquals(R.string.files_delete_more,
            fileDeleteContentMessage(question(Content.Counted(1_000, true)), "folder").resource)
        assertEquals(R.string.files_delete_link,
            fileDeleteContentMessage(question(Content.None, link = true), "folder").resource)
        assertEquals(R.string.files_delete_irreversible,
            fileDeleteContentMessage(question(Content.None, kind = FileKind.Other), "folder").resource)
        assertEquals(R.string.files_delete_denied, fileDeleteContentMessage(
            question(Content.Failed(FileFailure(FileEnd.Denied, ""))), "folder").resource)
    }

    @Test fun `file names replace control characters`() {
        assertEquals("one�two�three�four�five�six�seven�eight",
            fileNameText("one\ntwo\rthree\tfour\u0001five\u007fsix\u2028seven\u2029eight"))
        assertEquals("\uFFFD".repeat(9), fileNameText("\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069"))
        assertEquals("\uFFFDmain.kt", fileNameText("\uFEFFmain.kt"))
        assertEquals("\uFFFD\uFFFDa", fileNameText("\n\uFEFFa"))
        val snowman = "snowman ☃"
        assertSame(snowman, fileNameText(snowman))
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

    @Test fun `files agent row needs an available connected top level agent with web terminal`() {
        fun agent(status: String = "connected", parentId: String? = null) = WorkspaceAgent(
            id = "agent", name = "Agent", status = status, lifecycle = "running", parentId = parentId,
            displayApps = listOf("web_terminal"),
        )
        assertTrue(filesRowVisible(true, agent()))
        assertFalse(filesRowVisible(false, agent()))
        assertFalse(filesRowVisible(true, agent(status = "stopped")))
        assertFalse(filesRowVisible(true, agent(parentId = "parent")))
        assertFalse(filesRowVisible(true, agent().copy(displayApps = emptyList())))
        assertTrue(filesRowVisible(true, agent().copy(operatingSystem = "windows")))
    }
}
