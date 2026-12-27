package com.coder.agents.files

import com.coder.agents.conversation.RunningUploads
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class FileTransfersTest {
    private val path = "/work/app/file.txt".encodeUtf8()

    @After fun reset() { RunningUploads.onBegin = {} }

    private fun transfer(name: String = "file.txt") = FileTransfer(name)

    private suspend fun await(transfer: FileTransfer) {
        withTimeout(5_000) {
            while (transfer.state is FileTransfer.State.Running) delay(10)
        }
    }

    private suspend fun awaitRead(server: FileServer) {
        withTimeout(5_000) {
            while (server.sockets.singleOrNull()?.data()?.any { fields(it).getOrNull(1) == "read" } != true) delay(10)
        }
    }

    private fun FileServer.observeQuit(block: () -> Unit) {
        val requests = onRequest
        var watching = false
        onRequest = { socket, request ->
            if (!watching) {
                watching = true
                val send = socket.onSend
                socket.onSend = { input ->
                    if (input.getString("data") == "q quit\n") block()
                    send?.invoke(input)
                }
            }
            requests(socket, request)
        }
    }

    private fun hangingServer(scope: kotlinx.coroutines.CoroutineScope): FileServer {
        val server = FileServer(scope)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "at") atResponse(request, size = 1) else emptyList()
        }
        return server
    }

    private fun server(scope: kotlinx.coroutines.CoroutineScope, bytes: ByteArray = "abc".encodeToByteArray()): FileServer {
        val server = FileServer(scope)
        val sum = Cksum().apply { update(bytes) }.result()
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> atResponse(request, size = bytes.size.toLong())
                "read" -> readResponse(request, bytes.toByteString())
                "sum" -> sumResponse(request, sum)
                else -> emptyList()
            }
        }
        return server
    }

    @Test fun `success reports progress closes the stream and session`() = runBlocking {
        val server = server(this)
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val transfer = transfer()
        val output = ByteArrayOutputStream()
        var discarded = 0
        assertTrue(transfers.start(transfer, files, path, { output }, { discarded++ }))
        await(transfer)
        assertEquals(FileTransfer.State.Finished, transfer.state)
        assertEquals(3L, transfer.done)
        assertEquals(3L, transfer.total)
        assertArrayEquals("abc".encodeToByteArray(), output.toByteArray())
        assertEquals(0, discarded)
        assertEquals("q quit\n", server.sockets.single().data().last())
        assertTrue(RunningUploads.files.value.isEmpty())
    }

    @Test fun `cancel closes the stream discards once and closes the session`() = runBlocking {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "at") atResponse(request, size = 1) else emptyList()
        }
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val transfer = transfer()
        var closed = false
        var discarded = 0
        val output = object : ByteArrayOutputStream() {
            override fun close() { closed = true }
        }
        assertTrue(transfers.start(transfer, files, path, { output }, { discarded++ }))
        awaitRead(server)
        transfers.cancel()
        await(transfer)
        assertTrue((transfer.state as FileTransfer.State.Failed).error is CancellationException)
        assertNull(transfers.current)
        assertTrue(closed)
        assertEquals(1, discarded)
        assertTrue(server.sockets.single().cancellations > 0)
        assertTrue(RunningUploads.files.value.isEmpty())
    }

    @Test fun `cancel while opening closes the stream before discarding`() = runBlocking {
        val server = FileServer(this)
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val transfer = transfer()
        val opening = CountDownLatch(1)
        val release = CountDownLatch(1)
        val events = ConcurrentLinkedQueue<String>()
        val output = object : OutputStream() {
            override fun write(b: Int) {}
            override fun close() { events.add("close") }
        }
        assertTrue(transfers.start(transfer, files, path, {
            opening.countDown()
            check(release.await(5, TimeUnit.SECONDS))
            output
        }, { events.add("discard") }))
        yield()
        check(opening.await(5, TimeUnit.SECONDS))
        transfers.cancel()
        release.countDown()
        await(transfer)
        withTimeout(5_000) {
            while (transfers.current != null) delay(10)
        }
        assertEquals(listOf("close", "discard"), events.toList())
        assertNull(transfers.current)
    }

    @Test fun `a changed file fails and discards the partial target`() = runBlocking {
        val server = FileServer(this)
        var atCalls = 0
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "at" -> atResponse(request, size = 1, modified = if (++atCalls == 1) 1 else 2)
                "read" -> readResponse(request, "x".encodeUtf8())
                "sum" -> sumResponse(request, Cksum().apply { update("x".encodeToByteArray()) }.result())
                else -> emptyList()
            }
        }
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val transfer = transfer()
        var discarded = 0
        assertTrue(transfers.start(transfer, files, path, { ByteArrayOutputStream() }, { discarded++ }))
        await(transfer)
        assertTrue((transfer.state as FileTransfer.State.Failed).error is FileChanged)
        assertEquals(1, discarded)
    }

    @Test fun `target write failures are FileNotSaved and discard`() = runBlocking {
        for (failure in listOf(IOException("disk"), RuntimeException("provider"))) {
            val server = server(this)
            val files = WorkspaceFiles(server::open)
            val transfers = FileTransfers(this)
            val transfer = transfer()
            var closed = false
            var discarded = 0
            val output = object : OutputStream() {
                override fun write(b: Int) = throw failure
                override fun write(b: ByteArray, off: Int, len: Int) = throw failure
                override fun close() { closed = true }
            }
            assertTrue(transfers.start(transfer, files, path, { output }, { discarded++ }))
            await(transfer)
            val error = (transfer.state as FileTransfer.State.Failed).error
            assertTrue(error is FileNotSaved)
            assertTrue(generateSequence(error as Throwable?) { it.cause }.any { it === failure })
            assertTrue(closed)
            assertEquals(1, discarded)
        }
    }

    @Test fun `a running transfer rejects another and a failure can be replaced`() = runBlocking {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "at") atResponse(request, size = 1) else emptyList()
        }
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val first = transfer("first")
        assertTrue(transfers.start(first, files, path, { ByteArrayOutputStream() }, {}))
        awaitRead(server)
        assertFalse(transfers.start(transfer("second"), files, path, { ByteArrayOutputStream() }, {}))
        assertSame(first, transfers.current)
        transfers.cancel()
        await(first)

        val working = server(this)
        val nextFiles = WorkspaceFiles(working::open)
        val next = transfer("next")
        assertTrue(transfers.start(next, nextFiles, path, { ByteArrayOutputStream() }, {}))
        await(next)
        assertEquals(FileTransfer.State.Finished, next.state)
        assertSame(next, transfers.current)
    }

    @Test fun `session close runs on the transfer scope thread`() = runBlocking {
        val server = server(this)
        var closeThread: Thread? = null
        server.observeQuit { closeThread = Thread.currentThread() }
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val transfer = transfer()
        assertTrue(transfers.start(transfer, files, path, { ByteArrayOutputStream() }, {}))
        await(transfer)
        assertSame(Thread.currentThread(), closeThread)
    }

    @Test fun `finished share opens once after resume and dismisses`() = runBlocking {
        val server = server(this)
        val files = WorkspaceFiles(server::open)
        val transfers = FileTransfers(this)
        val owner = Any()
        val transfer = FileTransfer("file.txt", ShareTarget(File("share.txt"), "text/plain", owner))
        assertTrue(transfers.start(transfer, files, path, { ByteArrayOutputStream() }, {}))
        await(transfer)
        var opened = 0
        assertFalse(transfers.openFinishedShare(owner, resumed = false) { opened++ })
        assertEquals(0, opened)
        assertTrue(transfers.openFinishedShare(owner, resumed = true) {
            assertSame(transfer, it)
            opened++
        })
        assertEquals(1, opened)
        assertFalse(transfers.openFinishedShare(owner, resumed = true) { opened++ })
        assertEquals(1, opened)
        assertNull(transfers.current)
    }

    @Test fun `another files host cannot cancel or open a share`() = runBlocking {
        val transfers = FileTransfers(this)
        val runningServer = hangingServer(this)
        val runningOwner = FilesHost("workspace", "agent", "Files", true,
            WorkspaceFiles(runningServer::open), { null }, this, transfers,
            changes = FileChanges(runningServer::open))
        val runningOtherServer = hangingServer(this)
        val runningOther = FilesHost("workspace", "agent", "Files", true,
            WorkspaceFiles(runningOtherServer::open), { null }, this, transfers,
            changes = FileChanges(runningOtherServer::open))
        val running = FileTransfer("running.txt",
            ShareTarget(File("running.txt"), "text/plain", runningOwner))
        assertTrue(transfers.start(running, runningOwner.newSession(), path,
            { ByteArrayOutputStream() }, {}))
        awaitRead(runningServer)

        runningOther.close()
        assertSame(running, transfers.current)
        assertTrue(running.state is FileTransfer.State.Running)
        transfers.cancelShare(runningOwner)
        await(running)
        assertNull(transfers.current)

        val finishedServer = server(this)
        val finishedOwner = FilesHost("workspace", "agent", "Files", true,
            WorkspaceFiles(finishedServer::open), { null }, this, transfers,
            changes = FileChanges(finishedServer::open))
        val finishedOtherServer = hangingServer(this)
        val finishedOther = FilesHost("workspace", "agent", "Files", true,
            WorkspaceFiles(finishedOtherServer::open), { null }, this, transfers,
            changes = FileChanges(finishedOtherServer::open))
        val finished = FileTransfer("finished.txt",
            ShareTarget(File("finished.txt"), "text/plain", finishedOwner))
        assertTrue(transfers.start(finished, finishedOwner.newSession(), path,
            { ByteArrayOutputStream() }, {}))
        await(finished)

        finishedOther.close()
        assertSame(finished, transfers.current)
        assertEquals(FileTransfer.State.Finished, finished.state)
        var opened = 0
        assertFalse(transfers.openFinishedShare(finishedOther, resumed = true) { opened++ })
        assertEquals(0, opened)
        assertSame(finished, transfers.current)
        assertTrue(transfers.openFinishedShare(finishedOwner, resumed = true) {
            assertSame(finished, it)
            opened++
        })
        assertEquals(1, opened)
        assertNull(transfers.current)
    }

    @Test fun `closing the files host cancels a share but leaves a download`() = runBlocking {
        val shareServer = hangingServer(this)
        val shareTransfers = FileTransfers(this)
        val shareHost = FilesHost("workspace", "agent", "Files", true,
            WorkspaceFiles(shareServer::open), { null }, this, shareTransfers,
            changes = FileChanges(shareServer::open))
        val share = FileTransfer("share.txt", ShareTarget(File("share.txt"), "text/plain", shareHost))
        var shareDiscarded = 0
        assertTrue(shareTransfers.start(share, shareHost.newSession(), path,
            { ByteArrayOutputStream() }, { shareDiscarded++ }))
        awaitRead(shareServer)
        shareHost.close()
        await(share)
        assertNull(shareTransfers.current)
        assertEquals(1, shareDiscarded)

        val downloadServer = hangingServer(this)
        val downloadTransfers = FileTransfers(this)
        val downloadHost = FilesHost("workspace", "agent", "Files", true,
            WorkspaceFiles(downloadServer::open), { null }, this, downloadTransfers,
            changes = FileChanges(downloadServer::open))
        val download = FileTransfer("download.txt")
        assertTrue(downloadTransfers.start(download, downloadHost.newSession(), path,
            { ByteArrayOutputStream() }, {}))
        awaitRead(downloadServer)
        downloadHost.close()
        assertSame(download, downloadTransfers.current)
        assertTrue(download.state is FileTransfer.State.Running)
        downloadTransfers.cancel()
        await(download)
        assertNull(downloadTransfers.current)
    }
}
