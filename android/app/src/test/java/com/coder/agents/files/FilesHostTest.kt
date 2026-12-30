package com.coder.agents.files

import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FilesHostTest {
    private fun TestScope.settle() {
        repeat(8) { runCurrent() }
    }

    private fun host(
        server: FileServer,
        scope: TestScope,
        supported: Boolean = true,
        policy: suspend (FileHost) -> TransferBlock? = { null },
    ) = FilesHost("workspace", "agent", "Files", supported, WorkspaceFiles(server::open), policy, scope, FileTransfers(scope),
        changes = FileChanges(server::open))

    private fun response(
        request: String,
        entries: List<FileEntry> = emptyList(),
        pwd: String? = null,
    ): List<String> {
        val folder = fields(request)[2].decodeBase64()!!.utf8()
        return listingResponse(request, entries, pwd = pwd ?: folder)
    }

    @Test fun `support is fixed when the host is created`() = runTest {
        val server = FileServer(this)
        val host = host(server, this, supported = false)
        assertFalse(host.supported)
        host.close()
    }

    @Test fun `transfer files use an independent session`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.start()
        settle()
        val transferFiles = host.newSession()
        val listing = async { transferFiles.list("/work/app".encodeUtf8()) }
        settle()
        listing.await()
        assertEquals(2, server.sockets.size)
        transferFiles.close()
        host.close()
    }

    @Test fun `opening a file retries a failed policy request`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        var policyCalls = 0
        val host = host(server, this) {
            policyCalls++
            if (policyCalls == 1) throw IOException("policy failed")
            null
        }
        host.start()
        settle()
        assertNull(host.transfers)
        host.openFile("/work/app/a".encodeUtf8(), entry("a"))
        settle()
        assertEquals(2, policyCalls)
        assertEquals(Transfers.Allowed, host.transfers)
        host.close()
    }

    @Test fun `opened file keeps its path until the viewer closes`() = runTest {
        val server = FileServer(this)
        val host = host(server, this)
        val path = "/work/app/nested/result.txt".encodeUtf8()
        val entry = entry("nested/result.txt")
        host.openFile(path, entry)
        assertSame(entry, host.opened)
        assertEquals(path, host.openedPath)
        host.closeFile()
        assertNull(host.opened)
        assertNull(host.openedPath)
        host.close()
    }

    @Test fun `start lists the agent folder and asks the policy once`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request, listOf(entry("a"))) }
        var policyCalls = 0
        val host = host(server, this) {
            policyCalls++
            null
        }
        host.start()
        settle()
        assertEquals("/work/app", host.listing?.folder?.utf8())
        assertEquals(1, policyCalls)
        assertEquals(Transfers.Allowed, host.transfers)
        host.start()
        settle()
        assertEquals(1, policyCalls)
        assertEquals(1, server.sockets.size)
        host.close()
    }

    @Test fun `a failed policy is asked again by refresh`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        var policyCalls = 0
        val host = host(server, this) {
            policyCalls++
            if (policyCalls == 1) throw IOException("policy failed")
            null
        }
        host.start()
        settle()
        assertNull(host.transfers)
        assertNull(host.failure)
        assertEquals(1, policyCalls)
        host.refresh()
        settle()
        assertEquals(2, policyCalls)
        assertEquals(Transfers.Allowed, host.transfers)
        host.close()
    }

    @Test fun `open up and back follow folder history`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.start()
        settle()
        host.open("/work/app/one".encodeUtf8())
        settle()
        assertEquals("/work/app/one", host.listing?.folder?.utf8())
        host.open("/work/app/one/two".encodeUtf8())
        settle()
        assertEquals("/work/app/one/two", host.listing?.folder?.utf8())
        host.up()
        settle()
        assertEquals("/work/app/one", host.listing?.folder?.utf8())
        assertTrue(host.back())
        settle()
        assertEquals("/work/app/one/two", host.listing?.folder?.utf8())
        assertTrue(host.back())
        settle()
        assertEquals("/work/app/one", host.listing?.folder?.utf8())
        assertTrue(host.back())
        settle()
        assertEquals("/work/app", host.listing?.folder?.utf8())
        assertFalse(host.back())
        host.close()
    }

    @Test fun `opening a linked folder uses its real path`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "ls" && fields(request)[2].decodeBase64()!!.utf8() == "/work/app/link") {
                response(request, pwd = "/work/app/real")
            } else {
                response(request)
            }
        }
        val host = host(server, this)
        host.start()
        settle()
        host.open("/work/app/link".encodeUtf8())
        settle()
        assertEquals("/work/app/real", host.listing?.folder?.utf8())
        host.close()
    }

    @Test fun `a failed open keeps the current listing`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.start()
        settle()
        val old = host.listing
        server.onRequest = { _, request ->
            if (fields(request)[2].decodeBase64()!!.utf8() == "/bad") {
                listingResponse(request, emptyList(), end = FileEnd.Gone)
            } else {
                response(request)
            }
        }
        host.open("/bad".encodeUtf8())
        settle()
        assertSame(old, host.listing)
        assertTrue(host.failure is FileFailure)
        assertFalse(host.loading)
        host.close()
    }

    @Test fun `only the newest of two opens counts`() = runTest {
        val server = FileServer(this)
        var held = false
        server.onRequest = { _, request ->
            val folder = fields(request)[2].decodeBase64()!!.utf8()
            if (folder == "/first" && !held) {
                held = true
                emptyList()
            } else {
                response(request)
            }
        }
        val host = host(server, this)
        host.start()
        settle()
        host.open("/first".encodeUtf8())
        settle()
        assertTrue(held)
        host.open("/second".encodeUtf8())
        settle()
        assertEquals("/second", host.listing?.folder?.utf8())
        assertNull(host.failure)
        assertFalse(host.loading)
        host.close()
    }

    @Test fun `new searches cancel the old one and back clears search first`() = runTest {
        val server = FileServer(this)
        var held = false
        server.onRequest = { _, request ->
            if (fields(request)[1] == "find") {
                val pattern = fields(request)[4].decodeBase64()!!.utf8()
                if (pattern.contains("first") && !held) {
                    held = true
                    emptyList()
                } else {
                    listingResponse(request, listOf(entry("second")), pwd = null)
                }
            } else {
                response(request)
            }
        }
        val host = host(server, this)
        host.start()
        settle()
        host.query = " first "
        host.search()
        settle()
        assertTrue(held)
        assertTrue(host.searching)
        host.query = "second"
        host.search()
        settle()
        assertEquals("second", host.searched)
        assertEquals(listOf("second"), host.results?.entries?.map { it.text })
        assertFalse(host.searching)
        host.cancelSearch()
        assertNull(host.results)
        assertNull(host.searched)
        assertEquals("", host.query)

        host.query = "second"
        host.search()
        settle()
        val listing = host.listing
        assertTrue(host.back())
        assertNull(host.results)
        assertNull(host.searched)
        assertEquals("", host.query)
        assertSame(listing, host.listing)
        host.close()
    }

    @Test fun `search button is available only for an unsearched query`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "find") listingResponse(request, emptyList(), pwd = null)
            else response(request)
        }
        val host = host(server, this)
        host.start()
        settle()
        assertFalse(host.canStartSearch)
        host.query = " needle "
        assertTrue(host.canStartSearch)
        host.query = "   "
        assertFalse(host.canStartSearch)
        host.query = "needle"
        host.search()
        assertTrue(host.searching)
        assertFalse(host.canStartSearch)
        settle()
        assertFalse(host.searching)
        assertFalse(host.canStartSearch)
        host.query = "other"
        assertTrue(host.canStartSearch)
        host.search()
        settle()
        assertFalse(host.canStartSearch)
        host.cancelSearch()
        assertFalse(host.canStartSearch)
        host.close()
    }

    @Test fun `refresh repeats a shown search instead of the folder list`() = runTest {
        val server = FileServer(this)
        var lists = 0
        var finds = 0
        server.onRequest = { _, request ->
            when (fields(request)[1]) {
                "ls" -> {
                    lists++
                    response(request)
                }
                "find" -> {
                    finds++
                    listingResponse(request, listOf(entry("result")), pwd = null)
                }
                else -> response(request)
            }
        }
        val host = host(server, this)
        host.start()
        settle()
        host.query = "needle"
        host.search()
        settle()
        assertEquals(1, finds)
        assertEquals(1, lists)
        host.refresh()
        settle()
        assertEquals(2, finds)
        assertEquals(1, lists)
        assertEquals("needle", host.searched)
        assertEquals(listOf("result"), host.results?.entries?.map { it.text })
        host.close()
    }

    @Test fun `detach closes after thirty seconds and the next open reopens`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.attach()
        host.start()
        settle()
        host.detach()
        testScheduler.advanceTimeBy(29_000)
        runCurrent()
        host.open("/work/app/before".encodeUtf8())
        settle()
        assertEquals(1, server.sockets.size)
        testScheduler.advanceTimeBy(1_000)
        runCurrent()
        host.open("/work/app/after".encodeUtf8())
        settle()
        assertEquals(2, server.sockets.size)
        host.close()
    }

    @Test fun `a refresh while the page is away waits for its return`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.attach()
        host.start()
        settle()
        host.detach()
        testScheduler.advanceTimeBy(30_000)
        settle()
        host.refresh()
        settle()
        assertEquals(1, server.sockets.size)
        host.attach()
        settle()
        assertEquals(2, server.sockets.size)
        host.close()
    }

    @Test fun `attach within thirty seconds keeps the session`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.attach()
        host.start()
        settle()
        host.detach()
        testScheduler.advanceTimeBy(29_000)
        runCurrent()
        host.attach()
        testScheduler.advanceTimeBy(2_000)
        runCurrent()
        host.open("/work/app/after".encodeUtf8())
        settle()
        assertEquals(1, server.sockets.size)
        host.close()
    }

    @Test fun `policy survives folder navigation`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val release = CompletableDeferred<TransferBlock?>()
        var policyCalls = 0
        val host = host(server, this) {
            policyCalls++
            release.await()
        }
        host.start()
        settle()
        assertEquals(1, policyCalls)
        assertNull(host.transfers)
        host.open("/work/app/one".encodeUtf8())
        settle()
        host.up()
        settle()
        host.back()
        settle()
        assertEquals(1, policyCalls)
        assertNull(host.transfers)
        release.complete(null)
        settle()
        assertEquals(Transfers.Allowed, host.transfers)
        host.close()
    }

    @Test fun `back cancels a folder load without losing history`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request -> response(request) }
        val host = host(server, this)
        host.start()
        settle()
        host.open("/work/app/one".encodeUtf8())
        settle()
        val current = host.listing
        server.onRequest = { _, request ->
            if (fields(request)[2].decodeBase64()!!.utf8() == "/slow") emptyList() else response(request)
        }
        host.open("/slow".encodeUtf8())
        settle()
        assertTrue(host.loading)
        assertTrue(host.back())
        assertFalse(host.loading)
        assertSame(current, host.listing)
        assertTrue(host.back())
        settle()
        assertEquals("/work/app", host.listing?.folder?.utf8())
        host.close()
    }

    @Test fun `detach cancels search but keeps its query`() = runTest {
        val server = FileServer(this)
        server.onRequest = { _, request ->
            if (fields(request)[1] == "find") emptyList() else response(request)
        }
        val host = host(server, this)
        host.attach()
        host.start()
        settle()
        host.query = "needle"
        host.search()
        settle()
        assertTrue(host.searching)
        host.detach()
        testScheduler.advanceTimeBy(30_000)
        runCurrent()
        assertFalse(host.searching)
        assertNull(host.results)
        assertNull(host.searched)
        assertNull(host.searchFailure)
        assertEquals("needle", host.query)
        assertEquals(1, server.sockets.size)
        host.close()
    }

    @Test fun `detach restarts an unfinished first listing`() = runTest {
        val server = FileServer(this)
        var hold = true
        server.onRequest = { _, request ->
            if (hold && fields(request)[1] == "ls") emptyList() else response(request)
        }
        val host = host(server, this)
        host.attach()
        host.start()
        settle()
        assertTrue(host.loading)
        assertNull(host.listing)
        host.detach()
        testScheduler.advanceTimeBy(30_000)
        runCurrent()
        assertFalse(host.loading)
        hold = false
        host.attach()
        host.start()
        settle()
        assertEquals("/work/app", host.listing?.folder?.utf8())
        assertEquals(2, server.sockets.size)
        host.close()
    }

    @Test fun `an unavailable initial host is not retried`() = runTest {
        val server = FileServer(this)
        server.startupMissing = true
        var policyCalls = 0
        val host = host(server, this) {
            policyCalls++
            null
        }
        host.start()
        settle()
        assertTrue(host.failure is FilesUnavailable)
        assertEquals(1, server.sockets.size)
        assertEquals(0, policyCalls)
        host.close()
    }

    @Test fun `retry repeats a failed open`() = runTest {
        val server = FileServer(this)
        var fail = true
        server.onRequest = { _, request ->
            if (fail && fields(request)[2].decodeBase64()!!.utf8() == "/bad") {
                listingResponse(request, emptyList(), end = FileEnd.Gone)
            } else {
                response(request)
            }
        }
        val host = host(server, this)
        host.start()
        settle()
        host.open("/bad".encodeUtf8())
        settle()
        assertTrue(host.failure is FileFailure)
        fail = false
        host.retry()
        settle()
        assertEquals("/bad", host.listing?.folder?.utf8())
        assertNull(host.failure)
        host.close()
    }

}
