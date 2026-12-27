package com.coder.agents.files

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FileEditingTest {
    private val folder = "/work/app".encodeUtf8()
    private val name = "file".encodeUtf8()

    private fun TestScope.settle() {
        repeat(8) { runCurrent() }
    }

    private fun TestScope.editing(server: FileServer, changed: () -> Unit = {}): FileEditing =
        FileEditing(FileChanges(server::open), this, changed)

    private fun requests(server: FileServer): List<String> = server.sockets.flatMap { it.data() }
        .filter { it.startsWith("0123456789abcdef-") }

    @Test fun `question describes every entry kind and link`() = runTest {
        for (kind in FileKind.entries) {
            for (link in listOf(false, true)) {
                val server = FileServer(this)
                server.onRequest = { _, request ->
                    if (fields(request)[1] == "count") {
                        val id = fields(request)[0]
                        listOf("$id count 0", end(id))
                    } else emptyList()
                }
                val editing = editing(server)
                editing.ask(folder, entry("name", kind, link))
                settle()
                val question = editing.question!!
                assertEquals(folder, question.folder)
                assertEquals("name".encodeUtf8(), question.name)
                assertEquals(kind, question.kind)
                assertEquals(link, question.link)
                if (kind == FileKind.Folder && !link) assertEquals(Content.Counted(0, false), question.content)
                else assertEquals(Content.None, question.content)
                editing.close()
            }
        }
    }

    @Test fun `folder count distinguishes zero one limit and more`() = runTest {
        val cases = listOf(
            Triple(0, 0, false),
            Triple(1, 1, false),
            Triple(1_000, 1_000, false),
            Triple(1_001, 1_000, true),
        )
        for ((actual, value, more) in cases) {
            val server = FileServer(this)
            server.onRequest = { _, request ->
                val id = fields(request)[0]
                assertEquals("1002", fields(request)[4])
                listOf("$id count $actual", end(id))
            }
            val editing = editing(server)
            editing.ask(folder, entry("folder", FileKind.Folder))
            settle()
            assertEquals(Content.Counted(value, more), editing.question?.content)
            editing.close()
        }
    }

    @Test fun `failed count forbids deletion even when delete is called`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> listOf(end(fields(request)[0], FileEnd.Denied, "no")) }
        val editing = editing(server)
        editing.ask(folder, entry("folder", FileKind.Folder))
        settle()
        assertTrue(editing.question?.content is Content.Failed)
        editing.delete()
        settle()
        assertEquals(0, requests(server).count { fields(it)[1] == "rm" })
        assertNull(editing.notice)
        editing.close()
    }

    @Test fun `search result is split into its containing folder and raw name`() = runTest {
        val server = FileServer(this)
        val editing = editing(server)
        val rawName = "nested/line\nname".encodeUtf8()
        editing.ask(folder, FileEntry(rawName, FileKind.File, link = false, size = 0, modified = 0))
        assertEquals("/work/app/nested".encodeUtf8(), editing.question?.folder)
        assertEquals("line\nname".encodeUtf8(), editing.question?.name)
        assertEquals(folder to name, fileEntryLocation(folder, entry("file")))
        editing.close()
    }

    @Test fun `delete twice sends one removal`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> listOf(end(fields(request)[0])) }
        var changed = 0
        val editing = editing(server) { changed++ }
        editing.ask(folder, entry("file"))
        editing.delete()
        editing.delete()
        settle()
        assertEquals(1, requests(server).count { fields(it)[1] == "rm" })
        assertEquals(1, changed)
        assertNull(editing.question)
        assertFalse(editing.deleting)
        editing.close()
    }

    @Test fun `dismiss during count cancels the question without deleting`() = runTest {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        server.onRequest = { _, request ->
            if (fields(request)[1] == "count") started.complete(Unit)
            emptyList()
        }
        val editing = editing(server)
        editing.ask(folder, entry("folder", FileKind.Folder))
        started.await()
        editing.dismiss()
        settle()
        assertNull(editing.question)
        editing.delete()
        settle()
        assertEquals(0, requests(server).count { fields(it)[1] == "rm" })
        editing.close()
    }

    @Test fun `dismiss during deletion does nothing`() = runTest {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            if (fields(request)[1] == "rm") {
                requestId = fields(request)[0]
                started.complete(Unit)
            }
            emptyList()
        }
        var changed = 0
        val editing = editing(server) { changed++ }
        editing.ask(folder, entry("file"))
        editing.delete()
        started.await()
        editing.dismiss()
        assertTrue(editing.deleting)
        assertTrue(editing.question != null)
        server.sockets.single().bytes(end(requestId) + "\n")
        settle()
        assertNull(editing.question)
        assertFalse(editing.deleting)
        assertEquals(1, changed)
        editing.close()
    }

    @Test fun `lost deletion refreshes and leaves a notice`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "rm") listOf("LOSE") else emptyList()
        }
        var changed = 0
        val editing = editing(server) { changed++ }
        editing.ask(folder, entry("file"))
        editing.delete()
        settle()
        assertTrue(editing.notice is ChangeUnknown)
        assertEquals(name, editing.noticeQuestion?.name)
        assertEquals(1, changed)
        assertNull(editing.question)
        editing.dismissNotice()
        assertNull(editing.notice)
        editing.close()
    }

    @Test fun `lost deletion refreshes the shown folder`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "ls" -> listingResponse(request, emptyList(), pwd = "/work/app")
                "rm" -> listOf("LOSE")
                else -> emptyList()
            }
        }
        val host = FilesHost("workspace", "agent", "Files", true, WorkspaceFiles(server::open),
            { null }, this, FileTransfers(this), changes = FileChanges(server::open))
        host.start()
        settle()
        host.editing.ask(host.listing!!.folder, entry("file"))
        host.editing.delete()
        settle()
        assertEquals(2, requests(server).count { fields(it)[1] == "ls" })
        assertTrue(host.editing.notice is ChangeUnknown)
        host.close()
    }

    @Test fun `every answer refreshes unless it came before the deletion`() = runTest {
        val untouched = listOf(FileEnd.Home, FileEnd.Mount, FileEnd.Name, FileEnd.Denied)
        for (ending in listOf(FileEnd.Gone, FileEnd.Moved, FileEnd.Failed) + untouched) {
            val server = FileServer(this)
            server.onRequest = { _, request -> listOf(end(fields(request)[0], ending, "why")) }
            var changed = 0
            val editing = editing(server) { changed++ }
            editing.ask(folder, entry("file"))
            editing.delete()
            settle()
            assertEquals(ending.name, if (ending in untouched) 0 else 1, changed)
            assertTrue(editing.notice is FileFailure)
            editing.close()
        }
    }

    @Test fun `only what was shown as a folder is deleted as one`() = runTest {
        for (kind in FileKind.entries) {
            for (link in listOf(false, true)) {
                val server = FileServer(this)
                server.onRequest = { _, request ->
                    val id = fields(request)[0]
                    if (fields(request)[1] == "count") listOf("$id count 2", end(id)) else listOf(end(id))
                }
                val editing = editing(server)
                editing.ask(folder, entry("name", kind, link))
                settle()
                editing.delete()
                settle()
                val sent = fields(requests(server).single { fields(it)[1] == "rm" }).drop(4)
                assertEquals(if (kind == FileKind.Folder && !link) listOf("folder") else emptyList<String>(), sent)
                editing.close()
            }
        }
    }

    @Test fun `an open folder question counts again after the page was away`() = runTest {
        val server = FileServer(this)
        var count = 2
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            if (fields(request)[1] == "count") listOf("$id count $count", end(id)) else emptyList()
        }
        val editing = editing(server)
        editing.ask(folder, entry("folder", FileKind.Folder))
        settle()
        assertEquals(Content.Counted(2, false), editing.question?.content)
        editing.close()
        count = 7
        assertEquals(Content.Counting, editing.question?.content)
        editing.delete()
        settle()
        assertEquals(0, requests(server).count { fields(it)[1] == "rm" })
        editing.attach()
        settle()
        assertEquals(Content.Counted(7, false), editing.question?.content)
        editing.close()
    }

    @Test fun `a deletion refreshes the shown search`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "ls" -> listingResponse(request, listOf(entry("file")), pwd = "/work/app")
                "find" -> listingResponse(request, listOf(entry("nested/result.txt")), pwd = null)
                "rm" -> listOf(end(fields(request)[0]))
                else -> emptyList()
            }
        }
        val host = FilesHost("workspace", "agent", "Files", true, WorkspaceFiles(server::open),
            { null }, this, FileTransfers(this), changes = FileChanges(server::open))
        host.start()
        settle()
        host.query = "result"
        host.search()
        settle()
        assertEquals("result", host.searched)
        host.editing.ask(host.listing!!.folder, host.results!!.entries.single())
        host.editing.delete()
        settle()
        assertEquals(2, requests(server).count { fields(it)[1] == "find" })
        assertEquals(1, requests(server).count { fields(it)[1] == "ls" })
        assertEquals("result", host.searched)
        assertEquals(listOf("nested/result.txt"), host.results?.entries?.map { it.text })
        host.close()
    }

    @Test fun `page detach waits for a running deletion before closing changes`() = runTest {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "ls" -> listingResponse(request, listOf(entry("file")), pwd = "/work/app")
                "rm" -> {
                    requestId = fields(request)[0]
                    started.complete(Unit)
                    emptyList()
                }
                else -> emptyList()
            }
        }
        val host = FilesHost("workspace", "agent", "Files", true, WorkspaceFiles(server::open),
            { null }, this, FileTransfers(this), changes = FileChanges(server::open))
        host.attach()
        host.start()
        settle()
        host.editing.ask(host.listing!!.folder, entry("file"))
        host.editing.delete()
        started.await()
        val changeSocket = server.sockets[1]
        host.detach()
        testScheduler.advanceTimeBy(30_000)
        runCurrent()
        assertFalse(changeSocket.data().contains("q quit\n"))
        assertEquals(0, changeSocket.cancellations)
        changeSocket.bytes(end(requestId) + "\n")
        settle()
        assertTrue(changeSocket.data().contains("q quit\n"))
        host.close()
    }

    @Test fun `closing during a running deletion waits past thirty seconds`() = runTest {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            if (fields(request)[1] == "rm") {
                requestId = fields(request)[0]
                started.complete(Unit)
            }
            emptyList()
        }
        val editing = editing(server)
        editing.ask(folder, entry("file"))
        editing.delete()
        started.await()
        editing.close()
        testScheduler.advanceTimeBy(30_000)
        runCurrent()
        assertFalse(server.sockets.single().data().contains("q quit\n"))
        assertEquals(0, server.sockets.single().cancellations)
        server.sockets.single().bytes(end(requestId) + "\n")
        settle()
        assertTrue(server.sockets.single().data().contains("q quit\n"))
        assertFalse(editing.deleting)
    }

    @Test fun `new folder rejects invalid names without sending`() = runTest {
        for (text in listOf("", ".", "..", "a/b", "a\u0000b")) {
            val server = FileServer(this)
            val editing = editing(server)
            editing.askFolder(folder)
            editing.createFolder(text)
            settle()
            val state = editing.newFolder!!
            assertTrue(state.error is FileFailure)
            assertEquals(FileEnd.Name, (state.error as FileFailure).end)
            assertFalse(state.running)
            assertEquals(0, requests(server).count { fields(it)[1] == "mkdir" })
            editing.close()
        }
    }

    @Test fun `new folder keeps a taken name error and closes after success`() = runTest {
        for ((text, ending, succeeds) in listOf(
            Triple("taken", FileEnd.Exists, false),
            Triple("good", FileEnd.Ok, true),
        )) {
            val server = FileServer(this)
            server.onRequest = { _, request -> listOf(end(fields(request)[0], ending, "why")) }
            var changed = 0
            val editing = editing(server) { changed++ }
            editing.askFolder(folder)
            editing.createFolder(text)
            settle()
            if (succeeds) {
                assertNull(editing.newFolder)
                assertEquals(1, changed)
            } else {
                assertTrue(editing.newFolder?.error is FileFailure)
                assertEquals(ending, (editing.newFolder?.error as FileFailure).end)
                assertFalse(editing.newFolder?.running!!)
                assertEquals(0, changed)
            }
            assertEquals(text.encodeUtf8(),
                fields(requests(server).single { fields(it)[1] == "mkdir" })[3].decodeBase64())
            editing.close()
        }
    }
}
