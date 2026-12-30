package com.coder.agents.workspaces

import com.coder.agents.auth.SessionExpired
import java.io.IOException
import java.net.UnknownHostException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.junit.Assert.*
import org.junit.Test

class WorkspaceFeedTest {
    private val row = Workspace("1", "dev", "o", "owner", "t", "Linux",
        WorkspaceBuild("b", BuildStatus.Running, "start", "v", BuildStatus.Succeeded))
    private val failed = row.copy(id = "2", build = row.build.copy(status = BuildStatus.Failed))
    private val starting = row.copy(id = "3", build = row.build.copy(status = BuildStatus.Starting))

    @Test fun `saved page is stale until the first server answer`() = runBlocking {
        val confirmed = Instant.parse("2026-02-01T05:05:00Z")
        val savedPage = SavedWorkspacePage(WorkspacePage(listOf(row), 1), confirmed)
        val answer = CompletableDeferred<WorkspacePage>()
        val feed = WorkspaceFeed(saved = { savedPage }) { answer.await() }
        val job = launch { feed.run() }
        yield()

        assertEquals(savedPage.page, feed.page)
        assertEquals(confirmed, feed.confirmedAt)
        assertTrue(feed.stale)
        assertNull(feed.nextOffset)
        answer.complete(WorkspacePage(listOf(failed), 1))
        yield()
        assertEquals(WorkspacePage(listOf(failed), 1), feed.page)
        assertFalse(feed.stale)
        assertTrue(feed.confirmedAt != confirmed)
        job.cancelAndJoin()
    }

    @Test fun `failed first answer keeps the saved page stale`() = runBlocking {
        val savedPage = SavedWorkspacePage(WorkspacePage(listOf(row), 1), Instant.parse("2026-02-01T05:05:00Z"))
        val feed = WorkspaceFeed(saved = { savedPage }) { throw IOException() }
        val job = launch { feed.run() }
        yield()

        assertEquals(savedPage.page, feed.page)
        assertTrue(feed.stale)
        assertTrue(feed.failure is IOException)
        job.cancelAndJoin()
    }

    @Test fun `a failed first load reads the saved page after an empty initial read`() = runBlocking {
        val savedPage = SavedWorkspacePage(WorkspacePage(listOf(row), 1), Instant.parse("2026-02-01T05:05:00Z"))
        var reads = 0
        val feed = WorkspaceFeed(saved = {
            reads++
            if (reads == 1) null else savedPage
        }) { throw UnknownHostException() }
        val job = launch { feed.run() }
        yield()

        assertEquals(2, reads)
        assertEquals(savedPage.page, feed.page)
        assertTrue(feed.stale)
        assertTrue(feed.failure is UnknownHostException)
        job.cancelAndJoin()
    }

    @Test fun `count and poll speed reflect the loaded snapshot, not just the filtered rows`() = runBlocking {
        val feed = WorkspaceFeed { offset ->
            if (offset == 0) WorkspacePage(listOf(row, failed), 3) else WorkspacePage(listOf(starting), 3)
        }
        assertEquals(5_000L, feed.pollMillis)
        val job = launch { feed.run() }
        yield()
        assertEquals(30_000L, feed.pollMillis)
        assertEquals(2, feed.nextOffset)
        feed.more()
        yield()
        assertEquals(5_000L, feed.pollMillis)
        assertNull(feed.nextOffset)
        job.cancelAndJoin()
    }

    @Test fun `pagination advances by raw rows across duplicates and refresh shrinks to the new end`() = runBlocking {
        val offsets = mutableListOf<Int>()
        val feed = WorkspaceFeed { offset ->
            offsets.add(offset)
            when (offsets.size) {
                1 -> WorkspacePage(listOf(row, failed), 4)
                2 -> WorkspacePage(listOf(failed), 4)
                3 -> WorkspacePage(listOf(starting), 4)
                else -> WorkspacePage(listOf(row), 1)
            }
        }
        val job = launch { feed.run() }
        yield()
        feed.more()
        feed.more()
        yield()
        assertEquals(listOf(row, failed), feed.page!!.rows)
        feed.more()
        yield()
        assertEquals(listOf(row, failed, starting), feed.page!!.rows)
        feed.refresh()
        yield()
        assertEquals(listOf(row), feed.page!!.rows)
        assertEquals(listOf(0, 2, 3, 0), offsets)
        assertNull(feed.nextOffset)
        job.cancelAndJoin()
    }

    @Test fun `revoked permission clears old links on append and restored permission applies to the full refresh`() = runBlocking {
        var allowed = true
        val batches = mutableListOf<List<String>>()
        val feed = WorkspaceFeed(links = { ids ->
            batches.add(ids)
            if (allowed) ids.associateWith { "chat$it" } else null
        }) { offset -> WorkspacePage(listOf(if (offset == 0) row else failed), 2) }
        val job = launch { feed.run() }
        yield()
        assertEquals("chat1", feed.page!!.rows.single().chatId)
        allowed = false
        feed.more()
        yield()
        assertEquals(listOf(row, failed), feed.page!!.rows)
        allowed = true
        feed.refresh()
        yield()
        assertEquals(listOf("chat1", "chat2"), feed.page!!.rows.map { it.chatId })
        assertEquals(listOf(listOf("1"), listOf("2"), listOf("1", "2")), batches)
        job.cancelAndJoin()
    }

    @Test fun `refresh wins over repeated load more signals`() = runBlocking {
        val offsets = mutableListOf<Int>()
        val feed = WorkspaceFeed { offset ->
            offsets.add(offset)
            WorkspacePage(listOf(row), 2)
        }
        val job = launch { feed.run() }
        yield()
        feed.more()
        feed.refresh()
        feed.refresh()
        feed.more()
        yield()
        assertEquals(listOf(0, 0), offsets)
        assertEquals(1, feed.nextOffset)
        job.cancelAndJoin()
    }

    @Test fun `an immediate empty response always ends the pull indicator before the next gesture`() = runBlocking {
        var calls = 0
        val feed = WorkspaceFeed {
            if (++calls == 3) throw IOException()
            WorkspacePage(emptyList(), 0)
        }
        val job = launch { feed.run() }
        yield()
        repeat(2) {
            feed.pull()
            assertTrue(feed.refreshing)
            yield()
            assertFalse(feed.refreshing)
        }
        assertTrue(feed.failure is IOException)
        assertEquals(3, calls)
        job.cancelAndJoin()
    }

    @Test fun `a pull queued during a refresh keeps the indicator until the last load completes`() = runBlocking {
        val first = CompletableDeferred<Unit>()
        val last = CompletableDeferred<Unit>()
        var calls = 0
        val feed = WorkspaceFeed {
            when (++calls) {
                2 -> first.await()
                3 -> last.await()
            }
            WorkspacePage(listOf(row), 1)
        }
        val job = launch { feed.run() }
        yield()
        feed.pull()
        yield()
        feed.pull()
        first.complete(Unit)
        yield()
        assertEquals(3, calls)
        assertTrue(feed.refreshing)
        last.complete(Unit)
        yield()
        assertFalse(feed.refreshing)
        job.cancelAndJoin()
    }

    @Test fun `failed refresh keeps all old pages and stops polling until explicit retry`() = runBlocking {
        var calls = 0
        val feed = WorkspaceFeed { offset ->
            calls++
            if (calls == 4) throw IOException()
            WorkspacePage(listOf(if (offset == 1) failed else if (calls > 2) starting else row), 2)
        }
        val job = launch { feed.run() }
        yield()
        feed.more()
        yield()
        feed.refresh()
        yield()
        assertNull(feed.pollMillis)
        assertTrue(feed.failure is IOException)
        assertEquals(listOf(row, failed), feed.page!!.rows)
        feed.more()
        yield()
        assertEquals(4, calls)
        feed.refresh()
        yield()
        assertEquals(listOf(starting, failed), feed.page!!.rows)
        assertEquals(5_000L, feed.pollMillis)
        assertNull(feed.failure)
        job.cancelAndJoin()
    }

    @Test fun `cancellation is not an error and foreground restarts at the first page`() = runBlocking {
        val blocked = CompletableDeferred<Unit>()
        var calls = 0
        val feed = WorkspaceFeed { offset ->
            assertEquals(0, offset)
            if (++calls == 1) blocked.await()
            WorkspacePage(emptyList(), 0)
        }
        val background = launch { feed.run() }
        yield()
        assertTrue(feed.loading)
        background.cancelAndJoin()
        assertFalse(feed.loading)
        assertNull(feed.failure)
        val foreground = launch { feed.run() }
        yield()
        assertEquals(2, calls)
        assertEquals(0, feed.page!!.total)
        foreground.cancelAndJoin()
    }

    @Test fun `expired session escapes retry state`() {
        assertThrows(SessionExpired::class.java) { runBlocking { WorkspaceFeed { throw SessionExpired() }.run() } }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun `poll samples the focused page and one rotating page without losing links or pagination`() = runTest {
        val offsets = mutableListOf<Int>()
        val rows = MutableList(5) { row.copy(id = "w$it") }
        rows[0] = starting.copy(id = "w0")
        var linkPrefix = "old"
        val feed = WorkspaceFeed(links = { ids -> ids.associateWith { "$linkPrefix-$it" } }) { offset ->
            offsets.add(offset)
            WorkspacePage(listOf(rows[offset]), rows.size)
        }
        backgroundScope.launch { feed.run { "w1" } }
        runCurrent()
        repeat(3) {
            feed.more()
            runCurrent()
        }
        assertEquals(listOf(0, 1, 2, 3), offsets)
        assertEquals(4, feed.nextOffset)
        rows[1] = starting.copy(id = "w1")
        linkPrefix = "new"
        advanceTimeBy(5_000)
        runCurrent()
        assertEquals(listOf(1, 0), offsets.drop(4))
        assertEquals(BuildStatus.Starting, feed.page!!.rows[1].build.status)
        assertEquals(listOf("new-w0", "new-w1", "old-w2", "old-w3"), feed.page!!.rows.map { it.chatId })
        advanceTimeBy(5_000)
        runCurrent()
        assertEquals(listOf(1, 2), offsets.drop(6))
        assertEquals(4, feed.nextOffset)
        feed.more()
        runCurrent()
        assertEquals(listOf(4), offsets.drop(8))
        assertEquals(rows.map { it.id }, feed.page!!.rows.map { it.id })
        assertNull(feed.nextOffset)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun `poll detects reordered ids at the same count and reuses the sampled pages on reload and shrink`() = runTest {
        val offsets = mutableListOf<Int>()
        var rows = listOf(row, failed, starting, row.copy(id = "4"))
        val feed = WorkspaceFeed { offset ->
            offsets.add(offset)
            WorkspacePage(rows.drop(offset).take(1), rows.size)
        }
        backgroundScope.launch { feed.run { "2" } }
        runCurrent()
        repeat(2) {
            feed.more()
            runCurrent()
        }
        assertEquals(listOf(0, 1, 2), offsets)
        offsets.clear()
        rows = listOf(starting, failed, row, rows.last())
        advanceTimeBy(5_000)
        runCurrent()
        assertEquals(listOf(1, 0, 2), offsets)
        assertEquals(WorkspacePage(rows.take(3), 4), feed.page)
        assertEquals(3, feed.nextOffset)
        offsets.clear()
        rows = rows.take(2)
        advanceTimeBy(5_000)
        runCurrent()
        assertEquals(listOf(1, 0), offsets)
        assertEquals(WorkspacePage(rows, 2), feed.page)
        assertNull(feed.nextOffset)
    }
}
