package com.coder.agents.files

import com.coder.agents.conversation.RunningUploads
import com.coder.agents.conversation.TransferKind
import com.coder.agents.conversation.kind
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceUploadTest {
    private val folder = "/work/app".encodeUtf8()
    private val name = "file.txt".encodeUtf8()

    @After fun reset() { RunningUploads.onBegin = {} }

    private fun uploadServer(
        scope: kotlinx.coroutines.CoroutineScope,
        bytes: ByteArray = "abc".encodeToByteArray(),
        saveEnds: MutableList<FileEnd> = mutableListOf(),
    ): FileServer {
        val server = FileServer(scope)
        val sum = Cksum().apply { update(bytes) }.result()
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            when (fields(request)[1]) {
                "new" -> listOf(end(id))
                "part" -> listOf("$id go", end(id))
                "check" -> sumResponse(request, sum)
                "save" -> listOf(end(id, if (saveEnds.isEmpty()) FileEnd.Ok else saveEnds.removeAt(0)))
                else -> emptyList()
            }
        }
        return server
    }

    private fun requests(server: FileServer): List<String> = server.sockets.flatMap { it.data() }
        .filter { it.startsWith("0123456789abcdef-") }

    private fun saves(server: FileServer): List<String> = requests(server).filter { fields(it)[1] == "save" }

    private suspend fun awaitAsking(transfer: FileTransfer) = withTimeout(5_000) {
        while (transfer.state is FileTransfer.State.Running) delay(10)
    }

    private suspend fun awaitAsking(transfer: FileTransfer, reason: UploadQuestion) = withTimeout(5_000) {
        while (transfer.state !is FileTransfer.State.Asking ||
            (transfer.state as FileTransfer.State.Asking).reason != reason
        ) delay(10)
    }

    private suspend fun awaitFinished(transfer: FileTransfer) = withTimeout(5_000) {
        while (transfer.state is FileTransfer.State.Running || transfer.state is FileTransfer.State.Asking) delay(10)
    }

    private suspend fun awaitFailed(transfer: FileTransfer) = withTimeout(5_000) {
        while (transfer.state is FileTransfer.State.Running || transfer.state is FileTransfer.State.Asking) delay(10)
    }

    private suspend fun awaitCurrentNull(transfers: FileTransfers) = withTimeout(5_000) {
        while (transfers.current != null) delay(10)
    }

    private fun startUpload(
        transfers: FileTransfers,
        server: FileServer,
        transfer: FileTransfer = FileTransfer("file.txt", download = false),
        bytes: ByteArray = "abc".encodeToByteArray(),
        entries: List<FileEntry> = emptyList(),
        name: ByteString = this.name,
        onOpen: () -> Unit = {},
    ): FileTransfer {
        assertTrue(transfers.upload(transfer, FileChanges(server::open), folder, name, entries = entries, open = {
            onOpen()
            bytes.inputStream()
        }))
        return transfer
    }

    @Test fun `keep both names use raw bytes and the last ending`() {
        val cases = listOf(
            "a.txt" to "a (1).txt",
            "a.tar.gz" to "a.tar (1).gz",
            ".bashrc" to ".bashrc (1)",
            ".a.txt" to ".a (1).txt",
            "README" to "README (1)",
        )
        for ((original, expected) in cases) {
            assertEquals(expected.encodeUtf8(), keepBothName(original.encodeUtf8(), 1))
        }
        val original = byteArrayOf(0xff.toByte(), 'a'.code.toByte(), '.'.code.toByte(), 't'.code.toByte()).toByteString()
        val expected = byteArrayOf(
            0xff.toByte(), 'a'.code.toByte(), ' '.code.toByte(), '('.code.toByte(), '1'.code.toByte(),
            ')'.code.toByte(), '.'.code.toByte(), 't'.code.toByte(),
        ).toByteString()
        assertEquals(expected, keepBothName(original, 1))
    }

    @Test fun `upload sends once reports progress and finishes`() = runBlocking {
        val bytes = "abc".encodeToByteArray()
        val server = uploadServer(this, bytes)
        val transfers = FileTransfers(this)
        val transfer = FileTransfer("file.txt", download = false)
        transfer.progress(0, bytes.size.toLong())
        var opens = 0
        startUpload(transfers, server, transfer, bytes) { opens++ }
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertFalse(transfer.download)
        assertEquals(3L, transfer.done)
        assertEquals(3L, transfer.size)
        assertEquals(1, opens)
        assertEquals(listOf("new", "part", "check", "save"), requests(server).map { fields(it)[1] })
        assertEquals("new", fields(saves(server).single())[4])
        assertTrue(RunningUploads.files.value.isEmpty())
    }

    @Test fun `unusual names ask before opening and then a taken name`() = runBlocking {
        for (unusual in listOf(".bash_profile", "bad\u202ename.txt")) {
            val server = uploadServer(this)
            val transfers = FileTransfers(this)
            val transfer = FileTransfer(unusual, download = false)
            var opens = 0
            startUpload(transfers, server, transfer = transfer, name = unusual.encodeUtf8(),
                entries = listOf(entry(unusual))) { opens++ }
            awaitAsking(transfer, UploadQuestion.UnusualName)
            assertEquals(0, opens)
            assertTrue(server.sockets.isEmpty())
            transfers.confirmUpload()
            awaitAsking(transfer, FileEnd.Exists)
            assertEquals(0, opens)
            assertTrue(server.sockets.isEmpty())
            transfers.replace()
            awaitFinished(transfer)
            assertEquals(FileTransfer.State.Finished, transfer.state)
            assertEquals(1, opens)
            assertEquals(1, saves(server).size)
        }
    }

    @Test fun `cancelling an unusual name sends nothing`() = runBlocking {
        for (unusual in listOf(".bash_profile", "bad\u202ename.txt")) {
            val server = uploadServer(this)
            val transfers = FileTransfers(this)
            val transfer = FileTransfer(unusual, download = false)
            var opens = 0
            startUpload(transfers, server, transfer = transfer, name = unusual.encodeUtf8()) { opens++ }
            awaitAsking(transfer, UploadQuestion.UnusualName)
            transfers.cancel()
            awaitCurrentNull(transfers)
            assertEquals(0, opens)
            assertTrue(server.sockets.isEmpty())
            assertTrue((transfer.state as FileTransfer.State.Failed).error is CancellationException)
        }
    }

    @Test fun `ordinary name uploads without an unusual name question`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        val transfer = FileTransfer("notes.txt", download = false)
        var opens = 0
        startUpload(transfers, server, transfer = transfer, name = "notes.txt".encodeUtf8()) { opens++ }
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals(1, opens)
    }

    @Test fun `exists then replace keep both or cancel`() = runBlocking {
        for (answer in listOf("replace", "keepBoth", "cancel")) {
            val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists, FileEnd.Ok))
            val transfers = FileTransfers(this)
            val transfer = startUpload(transfers, server)
            awaitAsking(transfer)
            assertEquals(FileTransfer.State.Asking(FileEnd.Exists), transfer.state)
            assertEquals(1, saves(server).size)
            assertEquals("new", fields(saves(server).single())[4])
            when (answer) {
                "replace" -> transfers.replace()
                "keepBoth" -> transfers.keepBoth()
                else -> transfers.cancel()
            }
            if (answer == "cancel") {
                awaitCurrentNull(transfers)
                assertTrue(server.sockets.single().data().contains("q quit\n"))
                assertEquals(1, saves(server).size)
            } else {
                awaitFinished(transfer)
                assertEquals(FileTransfer.State.Finished, transfer.state)
                assertEquals(2, saves(server).size)
                assertEquals(if (answer == "replace") "replace" else "new", fields(saves(server)[1])[4])
                if (answer == "keepBoth") assertEquals("file (1).txt", transfer.name)
            }
            transfers.dismiss()
        }
    }

    @Test fun `listed name asks before upload and replace saves once`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        var opens = 0
        val transfer = startUpload(transfers, server, entries = listOf(entry("file.txt"))) { opens++ }
        awaitAsking(transfer, FileEnd.Exists)
        assertTrue((transfer.state as FileTransfer.State.Asking).canReplace)
        assertEquals(0, opens)
        assertTrue(server.sockets.isEmpty())
        transfers.replace()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals(1, opens)
        assertEquals(1, saves(server).size)
        assertEquals("replace", fields(saves(server).single())[4])
    }

    @Test fun `listed folder asks before upload and keeps both`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        var opens = 0
        val transfer = startUpload(transfers, server, entries = listOf(
            entry("file.txt", kind = FileKind.Folder), entry("file (1).txt"),
        )) { opens++ }
        awaitAsking(transfer, FileEnd.Exists)
        val asking = transfer.state as FileTransfer.State.Asking
        assertFalse(asking.canReplace)
        assertEquals(0, opens)
        assertTrue(server.sockets.isEmpty())
        transfers.replace()
        delay(50)
        assertSame(asking, transfer.state)
        assertEquals(0, opens)
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals("file (2).txt", transfer.name)
        assertEquals("new", fields(saves(server).single())[4])
    }

    @Test fun `replace that finds another existing name only keeps both`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists, FileEnd.Exists, FileEnd.Ok))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer, FileEnd.Exists)
        val first = transfer.state as FileTransfer.State.Asking
        assertTrue(first.canReplace)
        transfers.replace()
        withTimeout(5_000) {
            while (transfer.state !is FileTransfer.State.Asking || transfer.state === first) delay(10)
        }
        val second = transfer.state as FileTransfer.State.Asking
        assertFalse(second.canReplace)
        assertEquals(2, saves(server).size)
        transfers.replace()
        delay(50)
        assertSame(second, transfer.state)
        assertEquals(2, saves(server).size)
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals("file (1).txt", transfer.name)
        assertEquals(listOf("new", "replace", "new"), saves(server).map { fields(it)[4] })
    }

    @Test fun `listed keep both starts after the taken numbered names`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server,
            entries = listOf(entry("file.txt"), entry("file (1).txt")))
        awaitAsking(transfer, FileEnd.Exists)
        assertTrue(server.sockets.isEmpty())
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals("file (2).txt", transfer.name)
        assertEquals(listOf("file (2).txt"), saves(server).map { fields(it)[3].decodeBase64()!!.utf8() })
        assertEquals("new", fields(saves(server).single())[4])
    }

    @Test fun `listed link asks before upload and keeps both`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server, entries = listOf(entry("file.txt", link = true)))
        awaitAsking(transfer, FileEnd.Link)
        assertTrue(server.sockets.isEmpty())
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals("file (1).txt", transfer.name)
        assertEquals("new", fields(saves(server).single())[4])
    }

    @Test fun `cancelling a listed name opens no upload`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        var opens = 0
        val transfer = startUpload(transfers, server, entries = listOf(entry("file.txt"))) { opens++ }
        awaitAsking(transfer, FileEnd.Exists)
        transfers.cancel()
        awaitCurrentNull(transfers)
        assertEquals(0, opens)
        assertTrue(server.sockets.isEmpty())
        assertTrue(transfer.state is FileTransfer.State.Failed)
        assertTrue((transfer.state as FileTransfer.State.Failed).error is CancellationException)
    }

    @Test fun `unlisted name still asks after upload when save exists`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer, FileEnd.Exists)
        assertEquals(1, saves(server).size)
        assertEquals(listOf("new", "part", "check", "save"), requests(server).map { fields(it)[1] })
        transfers.cancel()
        awaitCurrentNull(transfers)
    }

    @Test fun `link allows keep both but not replace`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Link, FileEnd.Ok))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        assertEquals(FileTransfer.State.Asking(FileEnd.Link), transfer.state)
        transfers.replace()
        delay(50)
        assertEquals(1, saves(server).size)
        assertEquals(FileTransfer.State.Asking(FileEnd.Link), transfer.state)
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(2, saves(server).size)
        assertEquals("new", fields(saves(server)[1])[4])
        assertEquals("file (1).txt", transfer.name)
    }

    @Test fun `keep both tries consecutive taken names`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(
            FileEnd.Exists, FileEnd.Exists, FileEnd.Exists, FileEnd.Exists, FileEnd.Ok,
        ))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(
            listOf("file.txt", "file (1).txt", "file (2).txt", "file (3).txt", "file (4).txt"),
            saves(server).map { fields(it)[3].decodeBase64()!!.utf8() },
        )
        assertTrue(saves(server).all { fields(it)[4] == "new" })
    }

    @Test fun `two answers while saving send one save`() = runBlocking {
        val server = FileServer(this)
        val bytes = "abc".encodeToByteArray()
        val sum = Cksum().apply { update(bytes) }.result()
        val secondStarted = CompletableDeferred<Unit>()
        var secondId = ""
        var saveCount = 0
        server.onRequest = { _, request ->
            val id = fields(request)[0]
            when (fields(request)[1]) {
                "new" -> listOf(end(id))
                "part" -> listOf("$id go", end(id))
                "check" -> sumResponse(request, sum)
                "save" -> {
                    saveCount++
                    if (saveCount == 1) listOf(end(id, FileEnd.Exists)) else {
                        secondId = id
                        secondStarted.complete(Unit)
                        emptyList()
                    }
                }
                else -> emptyList()
            }
        }
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server, bytes = bytes)
        awaitAsking(transfer)
        transfers.replace()
        transfers.keepBoth()
        transfers.replace()
        secondStarted.await()
        assertEquals(2, saveCount)
        server.sockets.single().bytes(end(secondId) + "\n")
        awaitFinished(transfer)
        assertEquals(2, saveCount)
    }

    @Test fun `cancel while sending asking and saving discards`() = runBlocking {
        run {
            val server = FileServer(this@runBlocking)
            val started = CompletableDeferred<Unit>()
            var requestId = ""
            server.onRequest = { _, request ->
                if (fields(request)[1] == "new") {
                    requestId = fields(request)[0]
                    started.complete(Unit)
                }
                emptyList()
            }
            val transfers = FileTransfers(this@runBlocking)
            val transfer = startUpload(transfers, server)
            started.await()
            transfers.cancel()
            server.sockets.single().bytes(end(requestId) + "\n")
            awaitCurrentNull(transfers)
            assertTrue(transfer.state is FileTransfer.State.Failed)
            assertTrue((transfer.state as FileTransfer.State.Failed).error is CancellationException)
            assertTrue(server.sockets.single().data().contains("q quit\n"))
        }
        run {
            val server = uploadServer(this@runBlocking, saveEnds = mutableListOf(FileEnd.Exists))
            val transfers = FileTransfers(this@runBlocking)
            val transfer = startUpload(transfers, server)
            awaitAsking(transfer)
            transfers.cancel()
            awaitCurrentNull(transfers)
            assertTrue(server.sockets.single().data().contains("q quit\n"))
        }
        run {
            val server = FileServer(this@runBlocking)
            val bytes = "abc".encodeToByteArray()
            val sum = Cksum().apply { update(bytes) }.result()
            val secondStarted = CompletableDeferred<Unit>()
            var secondId = ""
            var saveCount = 0
            server.onRequest = { _, request ->
                val id = fields(request)[0]
                when (fields(request)[1]) {
                    "new" -> listOf(end(id))
                    "part" -> listOf("$id go", end(id))
                    "check" -> sumResponse(request, sum)
                    "save" -> {
                        saveCount++
                        if (saveCount == 1) listOf(end(id, FileEnd.Exists)) else {
                            secondId = id
                            secondStarted.complete(Unit)
                            emptyList()
                        }
                    }
                    else -> emptyList()
                }
            }
            val transfers = FileTransfers(this@runBlocking)
            val transfer = startUpload(transfers, server, bytes = bytes)
            awaitAsking(transfer)
            transfers.replace()
            secondStarted.await()
            transfers.cancel()
            server.sockets.single().bytes(end(secondId) + "\n")
            awaitCurrentNull(transfers)
            assertEquals(2, saveCount)
            assertTrue(server.sockets.single().data().contains("q quit\n"))
        }
    }

    @Test fun `lost connection fails sending asking and saving`() = runBlocking {
        run {
            val server = FileServer(this@runBlocking)
            server.onRequest = { _, _ -> listOf("LOSE") }
            val transfers = FileTransfers(this@runBlocking)
            val transfer = startUpload(transfers, server)
            awaitFailed(transfer)
            assertTrue(transfer.state is FileTransfer.State.Failed)
        }
        run {
            val server = uploadServer(this@runBlocking, saveEnds = mutableListOf(FileEnd.Exists))
            val transfers = FileTransfers(this@runBlocking)
            val transfer = startUpload(transfers, server)
            awaitAsking(transfer)
            server.sockets.single().lose()
            awaitFailed(transfer)
            val error = (transfer.state as FileTransfer.State.Failed).error
            assertEquals(IOException::class.java, error.javaClass)
        }
        run {
            val server = FileServer(this@runBlocking)
            val bytes = "abc".encodeToByteArray()
            val sum = Cksum().apply { update(bytes) }.result()
            val secondStarted = CompletableDeferred<Unit>()
            var saveCount = 0
            server.onRequest = { _, request ->
                val id = fields(request)[0]
                when (fields(request)[1]) {
                    "new" -> listOf(end(id))
                    "part" -> listOf("$id go", end(id))
                    "check" -> sumResponse(request, sum)
                    "save" -> {
                        saveCount++
                        if (saveCount == 1) listOf(end(id, FileEnd.Exists)) else {
                            secondStarted.complete(Unit)
                            emptyList()
                        }
                    }
                    else -> emptyList()
                }
            }
            val transfers = FileTransfers(this@runBlocking)
            val transfer = startUpload(transfers, server, bytes = bytes)
            awaitAsking(transfer)
            transfers.replace()
            secondStarted.await()
            server.sockets.single().lose()
            awaitFailed(transfer)
            assertTrue((transfer.state as FileTransfer.State.Failed).error is ChangeUnknown)
        }
    }

    @Test fun `upload is refused while a download runs`() = runBlocking {
        val downloadServer = FileServer(this)
        downloadServer.onRequest = { _, request ->
            if (fields(request)[1] == "at") atResponse(request, size = 1) else emptyList()
        }
        val transfers = FileTransfers(this)
        val download = FileTransfer("download.txt")
        assertTrue(transfers.start(download, WorkspaceFiles(downloadServer::open), "/work/app/file.txt".encodeUtf8(),
            { java.io.ByteArrayOutputStream() }, {}))
        withTimeout(5_000) {
            while (requests(downloadServer).none { fields(it)[1] == "read" }) delay(10)
        }
        val uploadServer = uploadServer(this)
        assertFalse(transfers.upload(FileTransfer("upload.txt", download = false), FileChanges(uploadServer::open),
            folder, name) { "abc".byteInputStream() })
        transfers.cancel()
        awaitFinished(download)
    }

    @Test fun `page close leaves an asking upload pending`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists))
        val transfers = FileTransfers(this)
        val host = FilesHost("workspace", "agent", "Files", true, WorkspaceFiles(server::open),
            { null }, this, transfers, changes = FileChanges(server::open))
        val transfer = FileTransfer("file.txt", download = false, workspaceId = host.workspaceId, agentId = host.agentId)
        assertTrue(transfers.upload(transfer, host.changes, folder, name) { "abc".byteInputStream() })
        awaitAsking(transfer)
        host.close()
        assertSame(transfer, transfers.current)
        assertEquals(FileTransfer.State.Asking(FileEnd.Exists), transfer.state)
        assertFalse(server.sockets.single().data().contains("q quit\n"))
        transfers.cancel()
        awaitCurrentNull(transfers)
    }

    @Test fun `upload direction feeds the notification kind`() = runBlocking {
        val server = FileServer(this)
        val started = CompletableDeferred<Unit>()
        var requestId = ""
        server.onRequest = { _, request ->
            if (fields(request)[1] == "new") {
                requestId = fields(request)[0]
                started.complete(Unit)
            }
            emptyList()
        }
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        started.await()
        assertEquals(TransferKind.Uploads, RunningUploads.files.value.kind)
        assertFalse(RunningUploads.files.value.single().download)
        transfers.cancel()
        server.sockets.single().bytes(end(requestId) + "\n")
        awaitCurrentNull(transfers)
    }

    @Test fun `successful upload refreshes the matching files host`() = runBlocking {
        val server = uploadServer(this)
        server.onRequest = { socket, request ->
            if (fields(request)[1] == "ls") listingResponse(request, emptyList(), pwd = "/work/app")
            else {
                val id = fields(request)[0]
                when (fields(request)[1]) {
                    "new" -> listOf(end(id))
                    "part" -> listOf("$id go", end(id))
                    "check" -> sumResponse(request, Cksum().apply { update("abc".encodeToByteArray()) }.result())
                    "save" -> listOf(end(id))
                    else -> emptyList()
                }
            }
        }
        val transfers = FileTransfers(this)
        val host = FilesHost("workspace", "agent", "Files", true, WorkspaceFiles(server::open),
            { null }, this, transfers, changes = FileChanges(server::open))
        host.start()
        withTimeout(5_000) { while (host.listing == null) delay(10) }
        val transfer = FileTransfer("file.txt", download = false, workspaceId = host.workspaceId, agentId = host.agentId)
        assertTrue(transfers.upload(transfer, host.changes, folder, name) { "abc".byteInputStream() })
        awaitFinished(transfer)
        withTimeout(5_000) { while (requests(server).count { fields(it)[1] == "ls" } < 2) delay(10) }
        host.close()
    }

    @Test fun `a failed replace is not sent again`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists, FileEnd.Failed))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        transfers.replace()
        awaitFailed(transfer)
        val error = (transfer.state as FileTransfer.State.Failed).error
        assertTrue(error is FileFailure)
        assertEquals(FileEnd.Failed, (error as FileFailure).end)
        assertEquals(2, saves(server).size)
        val requestCount = requests(server).size
        delay(50)
        assertEquals(requestCount, requests(server).size)
    }

    @Test fun `a file that ends early is not saved`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists))
        val transfers = FileTransfers(this)
        val transfer = FileTransfer("file.txt", download = false)
        transfer.progress(0, 4)
        startUpload(transfers, server, transfer)
        awaitFailed(transfer)
        assertTrue((transfer.state as FileTransfer.State.Failed).error is SourceFailed)
        assertEquals(listOf("new", "part"), requests(server).map { fields(it)[1] })
    }

    @Test fun `a file longer than announced is saved`() = runBlocking {
        val server = uploadServer(this)
        val transfers = FileTransfers(this)
        val transfer = FileTransfer("file.txt", download = false)
        transfer.progress(0, 2)
        startUpload(transfers, server, transfer)
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
    }

    @Test fun `a replaced file that is gone is saved as a new one`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(FileEnd.Exists, FileEnd.Gone, FileEnd.Ok))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        transfers.replace()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals(listOf("new", "replace", "new"), saves(server).map { fields(it)[4] })
        assertEquals(1, saves(server).map { fields(it)[3] }.distinct().size)
    }

    @Test fun `keep both never replaces a name`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(
            FileEnd.Exists, FileEnd.Exists, FileEnd.Ok,
        ))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals(3, saves(server).size)
        assertTrue(saves(server).all { fields(it)[4] == "new" })
    }

    @Test fun `99 taken numbers end as Failed with Exists`() = runBlocking {
        val server = uploadServer(this, saveEnds = MutableList(100) { FileEnd.Exists })
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        transfers.keepBoth()
        awaitFailed(transfer)
        val error = (transfer.state as FileTransfer.State.Failed).error
        assertTrue(error is FileFailure)
        assertEquals(FileEnd.Exists, (error as FileFailure).end)
        assertEquals(100, saves(server).size)
    }

    @Test fun `a link on a numbered name asks again`() = runBlocking {
        val server = uploadServer(this, saveEnds = mutableListOf(
            FileEnd.Exists, FileEnd.Link, FileEnd.Ok,
        ))
        val transfers = FileTransfers(this)
        val transfer = startUpload(transfers, server)
        awaitAsking(transfer)
        transfers.keepBoth()
        awaitAsking(transfer, FileEnd.Link)
        assertEquals(FileTransfer.State.Asking(FileEnd.Link), transfer.state)
        assertEquals("file (1).txt", transfer.name)
        assertEquals(2, saves(server).size)
        transfers.replace()
        delay(50)
        assertEquals(FileTransfer.State.Asking(FileEnd.Link), transfer.state)
        assertEquals(2, saves(server).size)
        transfers.keepBoth()
        awaitFinished(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals(
            listOf("file.txt", "file (1).txt", "file (2).txt"),
            saves(server).map { fields(it)[3].decodeBase64()!!.utf8() },
        )
    }

    @Test fun `uncertain saves refresh the matching files host`() = runBlocking {
        for (cancelWhileSaving in listOf(false, true)) {
            val server = FileServer(this)
            val secondStarted = CompletableDeferred<Unit>()
            var secondId = ""
            var saveCount = 0
            server.onRequest = { _, request ->
                val id = fields(request)[0]
                when (fields(request)[1]) {
                    "ls" -> listingResponse(request, emptyList(), pwd = "/work/app")
                    "new" -> listOf(end(id))
                    "part" -> listOf("$id go", end(id))
                    "check" -> sumResponse(request, Cksum().apply { update("abc".encodeToByteArray()) }.result())
                    "save" -> {
                        saveCount++
                        if (saveCount == 1) listOf(end(id, FileEnd.Exists)) else {
                            secondId = id
                            secondStarted.complete(Unit)
                            if (cancelWhileSaving) emptyList() else listOf("LOSE")
                        }
                    }
                    else -> emptyList()
                }
            }
            val transfers = FileTransfers(this)
            val host = FilesHost("workspace", "agent", "Files", true, WorkspaceFiles(server::open),
                { null }, this, transfers, changes = FileChanges(server::open))
            host.start()
            withTimeout(5_000) { while (host.listing == null) delay(10) }
            val transfer = FileTransfer("file.txt", download = false,
                workspaceId = host.workspaceId, agentId = host.agentId)
            assertTrue(transfers.upload(transfer, host.changes, folder, name) { "abc".byteInputStream() })
            awaitAsking(transfer)
            transfers.replace()
            secondStarted.await()
            if (cancelWhileSaving) {
                transfers.cancel()
                server.sockets.last().bytes(end(secondId) + "\n")
                awaitCurrentNull(transfers)
            } else {
                awaitFailed(transfer)
                assertTrue((transfer.state as FileTransfer.State.Failed).error is ChangeUnknown)
            }
            withTimeout(5_000) {
                while (requests(server).count { fields(it)[1] == "ls" } < 2) delay(10)
            }
            host.close()
        }
    }

    @Test fun `cancelling the account scope while asking closes without another save`() = runBlocking {
        val account = CoroutineScope(SupervisorJob() + coroutineContext.minusKey(Job))
        try {
            val server = uploadServer(account, saveEnds = mutableListOf(FileEnd.Exists))
            val transfers = FileTransfers(account)
            val transfer = startUpload(transfers, server)
            awaitAsking(transfer)
            account.cancel()
            awaitFailed(transfer)
            val socket = server.sockets.single()
            assertTrue(socket.data().contains("q quit\n") || socket.cancellations > 0)
            assertEquals(1, saves(server).size)
            delay(50)
            assertEquals(1, saves(server).size)
        } finally {
            account.cancel()
        }
    }
}
