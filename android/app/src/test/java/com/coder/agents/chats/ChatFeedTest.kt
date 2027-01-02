package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ChatFeedTest {
    private val first = List(50) { ChatSummary("$it", "Title $it", ChatStatus.Running, Instant.EPOCH) }

    @Test fun `pagination uses raw offset and reconnect refetches all pages without duplicates`() = runBlocking {
        val offsets = Channel<Int>(Channel.UNLIMITED)
        val feed = ChatFeed(ChatQuery()) { offset ->
            offsets.send(offset)
            if (offset == 0) ChatPage(first, 50) else ChatPage(listOf(first.last(), first.last().copy(id = "50")), 2)
        }
        val job = launch { feed.run() }
        withTimeout(2000) {
            assertEquals(0, offsets.receive())
            assertEquals(50, feed.nextOffset)
            assertFalse(feed.complete)
            feed.more()
            feed.more()
            assertEquals(50, offsets.receive())
            assertNull(feed.nextOffset)
            assertTrue(feed.complete)
            assertEquals(51, feed.rows!!.size)
            feed.refresh()
            assertEquals(0, offsets.receive())
            assertEquals(50, offsets.receive())
            assertEquals(51, feed.rows!!.size)
        }
        job.cancelAndJoin()
    }

    @Test fun `a feed that does not run asks nothing, and loads once when it runs again`() = runTest {
        var loads = 0
        val feed = ChatFeed(ChatQuery()) { loads++; ChatPage(first.take(1), 1) }
        feed.refresh()
        runCurrent()
        assertEquals(0, loads)
        val job = launch { feed.run() }
        runCurrent()
        assertEquals(1, loads)
        job.cancelAndJoin()
        repeat(3) { feed.refresh() }
        feed.committed("0", ChatEdit.Read(true))
        advanceTimeBy(60_000)
        assertEquals(1, loads)
        val again = launch { feed.run() }
        runCurrent()
        assertEquals(2, loads)
        advanceTimeBy(60_000)
        assertEquals(2, loads)
        again.cancelAndJoin()
    }

    private fun pages(offsets: MutableList<Int>, total: Int = 1_000) = ChatFeed(ChatQuery()) { offset ->
        offsets += offset
        val ids = (offset until minOf(offset + 50, total)).map { first[0].copy(id = "$it") }
        ChatPage(ids, ids.size)
    }

    @Test fun `a search loads page after page until the chat is there`() = runTest {
        val offsets = mutableListOf<Int>()
        val feed = pages(offsets)
        val run = launch { feed.run() }
        assertTrue(feed.seek("120"))
        assertEquals(listOf(0, 50, 100), offsets)
        assertTrue(feed.seek("3"))
        runCurrent()
        assertEquals(3, offsets.size)
        // Only the end of the list asks for more afterwards.
        feed.more()
        runCurrent()
        assertEquals(listOf(0, 50, 100, 150), offsets)
        run.cancelAndJoin()
    }

    @Test fun `a search ends after five more pages, at the end of the list and after a failure`() = runTest {
        val offsets = mutableListOf<Int>()
        val long = pages(offsets)
        val run = launch { long.run() }
        assertFalse(long.seek("999"))
        assertEquals(listOf(0, 50, 100, 150, 200, 250), offsets)
        run.cancelAndJoin()
        val short = pages(mutableListOf(), total = 60)
        val shortRun = launch { short.run() }
        assertFalse(short.seek("999"))
        assertTrue(short.complete)
        shortRun.cancelAndJoin()
        val broken = ChatFeed(ChatQuery()) { if (it == 0) ChatPage(first, 50) else throw IOException() }
        val brokenRun = launch { broken.run() }
        assertFalse(broken.seek("999"))
        assertTrue(broken.failed)
        assertEquals(50, broken.rows!!.size)
        brokenRun.cancelAndJoin()
    }

    @Test fun `a search of a complete list asks once for a new chat`() = runTest {
        var total = 2
        var loads = 0
        val feed = ChatFeed(ChatQuery()) { loads++; ChatPage(first.take(total), total) }
        val run = launch { feed.run() }
        runCurrent()
        total = 3
        assertTrue(feed.seek("2"))
        assertEquals(2, loads)
        run.cancelAndJoin()
    }

    @Test fun `a list of a project ignores what happens in other projects`() = runTest {
        var loads = 0
        val own = first[0].copy(projectId = "p")
        val feed = ChatFeed(ChatQuery(projectId = "p")) { loads++; ChatPage(listOf(own), 1) }
        val run = launch { feed.run() }
        runCurrent()
        feed.update(ChatWatch("status_change", first[1].copy(projectId = "q"), null, null, null))
        runCurrent()
        assertEquals(1, loads)
        feed.update(ChatWatch("status_change", own, null, null, null))
        runCurrent()
        assertEquals(2, loads)
        // It leaves for another project.
        feed.update(ChatWatch("project_change", own.copy(projectId = "q"), null, null, null))
        runCurrent()
        assertEquals(3, loads)
        run.cancelAndJoin()
    }

    @Test fun `a return loads once, when the watch opens or after a short wait without it`() = runTest {
        val loads = mutableListOf<Long>()
        val feed = ChatFeed(ChatQuery()) {
            loads += testScheduler.currentTime
            ChatPage(first.take(1).map { it.copy(title = "Load ${loads.size}") }, 1)
        }
        val start = launch { feed.run() }
        runCurrent()
        assertEquals(listOf(0L), loads)
        start.cancelAndJoin()

        val watched = launch { feed.run() }
        advanceTimeBy(300)
        assertEquals("Load 1", feed.rows!!.single().title)
        feed.refresh()
        advanceTimeBy(10_000)
        assertEquals(listOf(0L, 300L), loads)
        assertEquals("Load 2", feed.rows!!.single().title)
        watched.cancelAndJoin()

        val from = testScheduler.currentTime
        val alone = launch { feed.run() }
        advanceTimeBy(10_000)
        assertEquals(listOf(0L, 300L, from + 2_000), loads)
        feed.refresh()
        runCurrent()
        assertEquals(4, loads.size)
        alone.cancelAndJoin()
    }

    @Test fun `saved rows show before the first answer`() = runTest {
        val answer = CompletableDeferred<ChatPage>()
        val savedRows = listOf(first[0].copy(id = "saved", title = "Saved"))
        val savedKept = setOf("saved")
        val savedAt = Instant.EPOCH.plusSeconds(60)
        val feed = ChatFeed(ChatQuery(), saved = {
            SavedChatList(savedRows, savedKept, savedAt)
        }) { answer.await() }
        val job = launch { feed.run() }
        runCurrent()
        assertEquals(savedRows, feed.rows)
        assertEquals(savedKept, feed.kept)
        assertEquals(savedAt, feed.confirmedAt)
        assertTrue(feed.stale)
        assertFalse(feed.complete)

        answer.complete(ChatPage(first.take(1), 1))
        runCurrent()
        assertEquals(first.take(1), feed.rows)
        assertNull(feed.kept)
        assertFalse(feed.stale)
        assertTrue(feed.confirmedAt!! > savedAt)
        job.cancelAndJoin()
    }

    @Test fun `saved rows start the first load without the watch wait`() = runTest {
        val answer = CompletableDeferred<ChatPage>()
        val loads = mutableListOf<Long>()
        val savedRows = listOf(first[0].copy(id = "saved"))
        val feed = ChatFeed(ChatQuery(), saved = {
            SavedChatList(savedRows, setOf("saved"), Instant.EPOCH)
        }) {
            loads += testScheduler.currentTime
            answer.await()
        }
        val job = launch { feed.run() }
        runCurrent()
        assertEquals(listOf(0L), loads)
        assertEquals(savedRows, feed.rows)
        job.cancelAndJoin()
    }

    @Test fun `a failed first load keeps the saved rows`() = runTest {
        val savedRows = listOf(first[0].copy(id = "saved"))
        val savedKept = setOf("saved")
        var savedCalls = 0
        val feed = ChatFeed(ChatQuery(), saved = {
            savedCalls++
            SavedChatList(savedRows, savedKept, Instant.EPOCH)
        }) { throw ConnectException() }
        val job = launch { feed.run() }
        runCurrent()
        assertEquals(savedRows, feed.rows)
        assertEquals(savedKept, feed.kept)
        assertTrue(feed.stale)
        assertTrue(feed.failed)
        assertNull(feed.nextOffset)
        assertEquals(2, savedCalls)
        job.cancelAndJoin()
    }

    @Test fun `two failed loads use the latest saved kept`() = runTest {
        val kept = listOf(setOf("initial"), setOf("first failure"), setOf("second failure"))
        var savedCalls = 0
        val feed = ChatFeed(ChatQuery(), saved = {
            SavedChatList(emptyList(), kept[savedCalls++], Instant.EPOCH)
        }) { throw ConnectException() }
        val job = launch { feed.run() }
        runCurrent()
        assertEquals(setOf("first failure"), feed.kept)
        feed.refresh()
        runCurrent()
        assertEquals(setOf("second failure"), feed.kept)
        job.cancelAndJoin()
    }

    @Test fun `a failed refresh merges only missing saved rows`() = runBlocking {
        val child = first[1].copy(id = "child", parentId = "root")
        val root = first[0].copy(id = "root", children = listOf(child))
        val other = first[2].copy(id = "other")
        val loaded = listOf(root, other)
        val savedOnly = first[3].copy(id = "saved")
        val savedKept = setOf("child", "saved")
        val saved = SavedChatList(listOf(child, savedOnly), savedKept, Instant.EPOCH)
        var calls = 0
        val feed = ChatFeed(ChatQuery(), saved = { saved }) {
            when (++calls) {
                1, 3 -> ChatPage(loaded, loaded.size)
                2 -> throw ConnectException()
                else -> error("unexpected fetch")
            }
        }
        val job = launch { feed.run() }
        yield()
        assertEquals(loaded, feed.rows)
        assertNull(feed.kept)
        val confirmedAt = requireNotNull(feed.confirmedAt)

        feed.refresh()
        yield()
        assertEquals(listOf(root, other, savedOnly), feed.rows)
        assertEquals(1, feed.rows!!.flatMap { listOf(it) + it.children }.count { it.id == "child" })
        assertEquals(savedKept, feed.kept)
        assertEquals(confirmedAt, feed.confirmedAt)

        feed.refresh()
        yield()
        assertEquals(loaded, feed.rows)
        assertNull(feed.kept)
        job.cancelAndJoin()
    }

    @Test fun `an HTTP failure does not reload saved rows`() = runBlocking {
        var savedCalls = 0
        var calls = 0
        val feed = ChatFeed(ChatQuery(), saved = {
            savedCalls++
            null
        }) {
            if (++calls == 1) ChatPage(first.take(1), 1) else throw HttpFailure(500)
        }
        val job = launch { feed.run() }
        yield()
        assertEquals(first.take(1), feed.rows)
        assertEquals(1, savedCalls)
        savedCalls = 0

        feed.refresh()
        yield()
        assertEquals(0, savedCalls)
        assertNull(feed.kept)
        assertTrue(feed.failed)
        job.cancelAndJoin()
    }

    @Test fun `a timed out refresh does not make loaded rows stale`() = runBlocking {
        var calls = 0
        val feed = ChatFeed(ChatQuery()) {
            when (++calls) {
                1 -> ChatPage(first.take(1), 1)
                2 -> throw SocketTimeoutException()
                else -> ChatPage(first.take(2), 2)
            }
        }
        val job = launch { feed.run() }
        yield()
        assertEquals(first.take(1), feed.rows)
        assertFalse(feed.stale)

        feed.refresh()
        yield()
        assertTrue(feed.failed)
        assertFalse(feed.stale)
        assertEquals(first.take(1), feed.rows)

        feed.refresh()
        yield()
        assertFalse(feed.failed)
        assertEquals(first.take(2), feed.rows)
        job.cancelAndJoin()
    }

    @Test fun `an in-flight stale response cannot clobber a newer watch title`() = runBlocking {
        val pending = CompletableDeferred<ChatPage>()
        val feed = ChatFeed(ChatQuery()) { pending.await() }
        val job = launch { feed.run() }
        yield()
        feed.update(ChatWatch("title_change", first.first().copy(title = "New"), null, null, null))
        pending.complete(ChatPage(first, 50))
        yield()
        assertEquals("New", feed.rows!!.first().title)
        job.cancelAndJoin()
    }

    @Test fun `reading in a pane clears only that chat through stale loads and fresh watch frames`() = runBlocking {
        val rows = first.take(2).map { it.copy(unread = true) }
        val feed = ChatFeed(ChatQuery()) { ChatPage(rows, rows.size) }
        val job = launch { feed.run() }
        yield()
        feed.viewing("0")
        assertEquals(listOf("1"), feed.rows!!.filter { it.unread }.map { it.id })
        feed.update(ChatWatch("status_change", rows[0], null, null, null))
        assertEquals(false, feed.rows!!.first().unread)
        yield()
        assertEquals(false, feed.rows!!.first().unread)
        feed.viewing("1")
        assertTrue(feed.rows!!.none { it.unread })
        feed.update(ChatWatch("status_change", rows[0], null, null, null))
        assertTrue(feed.rows!!.first().unread)
        job.cancelAndJoin()
    }

    @Test fun `opening a child while fetching clears it without hiding its unread parent`() = runBlocking {
        val child = first[1].copy(unread = true, parentId = "0")
        val row = first[0].copy(unread = true, children = listOf(child))
        val page = CompletableDeferred<ChatPage>()
        val feed = ChatFeed(ChatQuery(ChatFilter.Unread.apply(ChatFilters.default))) { page.await() }
        val job = launch { feed.run() }
        yield()
        feed.viewing(child.id)
        feed.viewing(null)
        page.complete(ChatPage(listOf(row), 1))
        yield()
        assertEquals(child.copy(unread = false), feed.rows!!.single().children.single())
        feed.viewing(row.id)
        assertTrue(feed.rows!!.isEmpty())
        job.cancelAndJoin()
    }

    @Test fun `unreachable refresh keeps cached chats and retry replaces the failure with a fresh page`() = runBlocking {
        val refused = ConnectException()
        var calls = 0
        val feed = ChatFeed(ChatQuery()) {
            when (++calls) {
                1 -> ChatPage(first, first.size)
                2 -> throw refused
                else -> ChatPage(first.take(1), 1)
            }
        }
        val job = launch { feed.run() }
        yield()
        feed.refresh()
        yield()
        assertEquals(refused, feed.failure)
        assertEquals(first, feed.rows)
        feed.refresh()
        yield()
        assertNull(feed.failure)
        assertEquals(first.take(1), feed.rows)
        assertNull(feed.nextOffset)
        job.cancelAndJoin()
    }

    @Test fun `failed next page keeps data and waits for retry`() = runBlocking {
        var calls = 0
        val feed = ChatFeed(ChatQuery()) { offset ->
            calls++
            if (offset != 0) throw IOException()
            ChatPage(first, 50)
        }
        val job = launch { feed.run() }
        yield()
        feed.more()
        yield()
        assertTrue(feed.failed)
        feed.more()
        yield()
        assertEquals(2, calls)
        assertEquals(first, feed.rows)
        job.cancelAndJoin()
    }

    @Test fun `optimistic changes do not mutate fresh socket state and retain child scope`() = runBlocking {
        val child = first[1].copy(parentId = "0", unread = true)
        val root = first[0].copy(children = listOf(child), projectId = "p", unread = true)
        val query = ChatQuery(ChatFilter.Unread.apply(ChatFilters.default), projectId = "p")
        val feed = ChatFeed(query) { ChatPage(listOf(root), 1) }
        val job = launch { feed.run() }
        yield()
        fun preview(edit: ChatEdit) = query.preview(feed.rows!!, root.id, edit)
        assertTrue(preview(ChatEdit.Move("p2")).isEmpty())
        assertTrue(preview(ChatEdit.Archive(true)).isEmpty())
        assertTrue(preview(ChatEdit.Read(true)).isEmpty())
        assertEquals("Title 0", preview(ChatEdit.Rename("Not yet")).single().title)
        val changed = child.copy(title = "Watch")
        feed.update(ChatWatch("title_change", changed, null, null, null))
        val shown = query.preview(feed.rows!!, child.id, ChatEdit.Read(true))
        assertEquals(changed.copy(unread = false), shown.chat(child.id))
        assertTrue(shown.single().unread)
        assertEquals(changed, feed.rows!!.chat(child.id))
        assertEquals(root.copy(children = listOf(changed)), feed.rows!!.single())
        job.cancelAndJoin()
    }

    @Test fun `an unread list drops read rows under any filter mix and no other filter drops a row early`() = runBlocking {
        val rows = first.take(3).map { it.copy(unread = true) }
        val mixes = listOf(
            ChatFilters.default.selectUnread(true).selectPR(PrStatus.Open, true),
            ChatFilters.default.selectUnread(true).selectStatus(ChatStatusOption.Waiting, false),
        )
        for (filters in mixes) {
            val feed = ChatFeed(ChatQuery(filters)) { ChatPage(rows, rows.size) }
            val job = launch { feed.run() }
            yield()
            feed.viewing("0")
            assertEquals(listOf("1", "2"), feed.rows!!.map { it.id })
            assertEquals(listOf("2"), feed.query.preview(feed.rows!!, "1", ChatEdit.Read(true)).map { it.id })
            job.cancelAndJoin()
        }
        // A row that no longer matches Working stays until the refetch, also when it is read or pinned.
        val working = ChatQuery(ChatFilter.Working.apply(ChatFilters.default))
        val waiting = listOf(rows[0].copy(status = ChatStatus.Waiting))
        assertEquals(listOf("0"), working.preview(waiting, "0", ChatEdit.Read(true)).map { it.id })
        assertEquals(listOf("0"), working.preview(waiting, "0", ChatEdit.Pin(true)).map { it.id })
    }

    @Test fun `reorder renumbers the pins in the middle at both ends and clamps past the last`() {
        val pins = listOf(
            first[0].copy(pinOrder = 1),
            first[1].copy(pinOrder = 2),
            first[2].copy(pinOrder = 3),
        )
        fun order(id: String, position: Int) =
            ChatQuery().preview(pins, id, ChatEdit.Reorder(position))
                .filter { (it.pinOrder ?: 0) > 0 }.sortedBy { it.pinOrder }.map { it.id }
        // Move up sends the row's index: the middle pin takes the top.
        assertEquals(listOf("1", "0", "2"), order("1", 1))
        // Move down sends index + 2: the first pin moves below the second.
        assertEquals(listOf("1", "0", "2"), order("0", 2))
        // The last pin moves up to the top and the first moves down to the end.
        assertEquals(listOf("2", "0", "1"), order("2", 1))
        assertEquals(listOf("1", "2", "0"), order("0", 3))
        // The server clamps the position into the pinned count.
        assertEquals(listOf("1", "2", "0"), order("0", 9))
        // Unknown and unpinned chats leave the rows alone.
        val unchanged = ChatQuery().preview(pins, "missing", ChatEdit.Reorder(1))
        assertEquals(pins, unchanged)
        assertEquals(pins, ChatQuery().preview(pins, first[3].id, ChatEdit.Reorder(1)))
    }

    @Test fun `a committed reorder survives a stale page, a live watch frame and a failed refetch`() = runBlocking {
        val pins = listOf(
            first[0].copy(pinOrder = 1),
            first[1].copy(pinOrder = 2),
            first[2].copy(pinOrder = 3),
        )
        val stale = CompletableDeferred<ChatPage>()
        var calls = 0
        val feed = ChatFeed(ChatQuery()) {
            when (++calls) {
                1 -> ChatPage(pins, 3)
                2 -> stale.await()
                3 -> throw IOException()
                // The server renumbered every pin around the moved chat.
                else -> ChatPage(listOf(pins[1].copy(pinOrder = 1), pins[0].copy(pinOrder = 2), pins[2]), 3)
            }
        }
        val job = launch { feed.run() }
        withTimeout(2000) {
            yield()
            feed.refresh()
            yield()
            feed.committed("1", ChatEdit.Reorder(1))
            // A watch frame for the moved chat arrives while the request runs.
            feed.update(ChatWatch("status_change", pins[1].copy(updatedAt = Instant.EPOCH.plusSeconds(60)), null, null, null))
            stale.complete(ChatPage(pins, 3))
            yield()
            assertTrue(feed.failed)
            // The optimistic renumbering holds: the moved pin leads, the
            // watch frame did not restore its old position.
            assertEquals(listOf("0", "1", "2"), feed.rows!!.map { it.id })
            assertEquals(listOf(2, 1, 3), feed.rows!!.map { it.pinOrder })
            assertEquals(listOf("1", "0", "2"),
                feed.rows!!.filter { (it.pinOrder ?: 0) > 0 }.sortedBy { it.pinOrder }.map { it.id })
            feed.refresh()
            yield()
            assertFalse(feed.failed)
            assertEquals(listOf("1", "0", "2"), feed.rows!!.map { it.id })
            assertEquals(listOf(1, 2, 3), feed.rows!!.map { it.pinOrder })
        }
        job.cancelAndJoin()
    }

    @Test fun `a committed pin survives stale inflight results and failed refetch until canonical order arrives`() = runBlocking {
        val pending = CompletableDeferred<ChatPage>()
        val rows = listOf(first[0].copy(pinOrder = 3), first[1])
        var calls = 0
        val feed = ChatFeed(ChatQuery()) {
            when (++calls) {
                1 -> ChatPage(rows, 2)
                2 -> pending.await()
                3 -> throw IOException()
                else -> ChatPage(rows.map { it.copy(pinOrder = 1 + it.id.toInt()) }, 2)
            }
        }
        val job = launch { feed.run() }
        yield()
        feed.refresh()
        yield()
        feed.committed("1", ChatEdit.Pin(true))
        pending.complete(ChatPage(rows, 2))
        yield()
        assertTrue(feed.failed)
        assertEquals(4, feed.rows!!.last().pinOrder)
        feed.refresh()
        yield()
        assertEquals(2, feed.rows!!.last().pinOrder)
        job.cancelAndJoin()
    }

    @Test fun `accepted inserts follow the archive, unread, chat status and project filters`() {
        val row = ChatSummary("c", "Title", ChatStatus.Waiting, Instant.EPOCH)
        assertTrue(ChatQuery().accepts(row))
        assertFalse(ChatQuery().accepts(row.copy(archived = true)))
        assertTrue(ChatQuery(ChatFilters(archived = true)).accepts(row.copy(archived = true)))
        assertFalse(ChatQuery(ChatFilters(archived = true)).accepts(row))
        assertTrue(ChatQuery(ChatFilters(unread = true)).accepts(row.copy(unread = true)))
        assertFalse(ChatQuery(ChatFilters(unread = true)).accepts(row))
        val working = ChatQuery(ChatFilter.Working.apply(ChatFilters.default))
        assertTrue(working.accepts(row.copy(status = ChatStatus.Running)))
        assertTrue(working.accepts(row.copy(status = ChatStatus.Interrupting)))
        assertFalse(working.accepts(row))
        assertFalse(ChatQuery(projectId = "p").accepts(row))
        assertTrue(ChatQuery(projectId = "p").accepts(row.copy(projectId = "p")))
    }

    @Test fun `a merged row stays in a filtered list until refetch and a search row drops when it stops matching`() = runBlocking {
        val filters = ChatFilter.Working.apply(ChatFilters.default)
        val row = first[0]
        val merged = row.copy(status = ChatStatus.Waiting, updatedAt = Instant.EPOCH.plusSeconds(60))
        val refetch = CompletableDeferred<ChatPage>()
        val calls = Channel<Int>(Channel.UNLIMITED)
        var n = 0
        val feed = ChatFeed(ChatQuery(filters)) {
            calls.trySend(++n)
            if (n == 1) ChatPage(listOf(row), 1) else refetch.await()
        }
        val job = launch { feed.run() }
        withTimeout(2000) {
            assertEquals(1, calls.receive())
            feed.update(ChatWatch("status_change", merged, null, null, null))
            // The event refetches, but until the response lands the row stays in place.
            assertEquals(listOf(ChatStatus.Waiting), feed.rows!!.map { it.status })
            refetch.complete(ChatPage(listOf(row), 1))
            assertEquals(2, calls.receive())
            assertEquals(listOf(ChatStatus.Running), feed.rows!!.map { it.status })
        }
        job.cancelAndJoin()

        val search = CompletableDeferred<ChatPage>()
        var m = 0
        val searched = ChatFeed(ChatQuery(filters, search = "fix")) {
            calls.trySend(++m + 100)
            if (m == 1) ChatPage(listOf(row.copy(title = "fix")), 1) else search.await()
        }
        val searchJob = launch { searched.run() }
        withTimeout(2000) {
            assertEquals(101, calls.receive())
            searched.update(ChatWatch("status_change", merged, null, null, null))
            // Search results drop the row until their own refetch lands.
            assertTrue(searched.rows!!.isEmpty())
            search.complete(ChatPage(listOf(row.copy(title = "fix")), 1))
            assertEquals(102, calls.receive())
            assertEquals(listOf(ChatStatus.Running), searched.rows!!.map { it.status })
        }
        searchJob.cancelAndJoin()
    }

    @Test fun `a diff status change refetches only when pull request filters are applied`() = runBlocking {
        val filters = ChatFilters.default.selectPR(PrStatus.Open, true)
        val diff = ChatDiff(DiffRef("origin", "main"), "open", "https://example.org/pull/1", 1, 0)
        val pending = CompletableDeferred<ChatPage>()
        val calls = Channel<Int>(Channel.UNLIMITED)
        var n = 0
        val feed = ChatFeed(ChatQuery(filters)) {
            calls.trySend(++n)
            if (n == 1) ChatPage(first.take(1), 1) else pending.await()
        }
        val job = launch { feed.run() }
        withTimeout(2000) {
            assertEquals(1, calls.receive())
            feed.update(ChatWatch("diff_status_change", first[0].copy(primary = diff), diff, null, null))
            assertEquals(2, calls.receive())
            pending.complete(ChatPage(first.take(1), 1))
            yield()
            // The refetch converges on the canonical page state.
            assertEquals(first.take(1), feed.rows)
        }
        job.cancelAndJoin()

        // Without pull request filters the same event merges in place only.
        var m = 0
        val plain = ChatFeed(ChatQuery()) {
            if (++m > 1) throw IllegalStateException("unexpected refetch")
            ChatPage(first.take(1), 1)
        }
        val plainJob = launch { plain.run() }
        yield()
        plain.update(ChatWatch("diff_status_change", first[0].copy(primary = diff), diff, null, null))
        yield()
        assertEquals(listOf("open"), plain.rows!!.map { it.primary?.state })
        plainJob.cancelAndJoin()
    }

    @Test fun `an accepted edit outlives the screen and blocks a second edit until consumed`() = runBlocking {
        val release = CompletableDeferred<Unit>()
        val calls = mutableListOf<ChatEdit>()
        val writes = ChatWrites { _, edit ->
            calls.add(edit)
            release.await()
            throw IOException("Refused")
        }
        val old = CoroutineScope(coroutineContext + Job())
        val pin = ChatEdit.Pin(true)
        writes.submit(old, "c", pin)
        old.cancel()
        writes.submit(this, "c", ChatEdit.Read(true))
        val write = writes.pending.getValue("c")
        assertEquals(pin, write.edit)
        release.complete(Unit)
        assertEquals("Refused", withTimeout(2000) { write.result.await() }?.message)
        assertEquals(listOf(pin), calls)
        assertTrue(writes.consume("c", write))
        assertTrue(writes.pending.isEmpty())
    }

    @Test fun `only an accepted read change leaves a mark`() = runBlocking {
        val writes = ChatWrites { id, _ -> if (id == "refused") throw IOException("Refused") }
        writes.submit(this, "refused", ChatEdit.Read(true))
        writes.submit(this, "pinned", ChatEdit.Pin(true))
        writes.submit(this, "read", ChatEdit.Read(true))
        writes.submit(this, "unread", ChatEdit.Read(false))
        assertEquals(mapOf("read" to true, "unread" to false), writes.readMarks.mapValues { it.value.read })
    }

    @Test fun `pins count as moving until every pin, move or archive write settles`() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val writes = ChatWrites { _, _ -> gate.await() }
        writes.submit(this, "a", ChatEdit.Read(true))
        assertFalse(writes.movingPins)
        val edits = listOf(ChatEdit.Reorder(2), ChatEdit.Pin(false), ChatEdit.Archive(true))
        edits.forEachIndexed { index, edit -> writes.submit(this, "$index", edit) }
        for (index in edits.indices) {
            assertTrue(writes.movingPins)
            assertTrue(writes.consume("$index", writes.pending.getValue("$index")))
        }
        gate.complete(Unit)
        assertFalse(writes.movingPins)
    }

    @Test fun `independent chats write concurrently and a stale consume never drops the replacement`() = runBlocking {
        val release = CompletableDeferred<Unit>()
        val dispatches = mutableListOf<Pair<String, ChatEdit>>()
        val pin = ChatEdit.Pin(true)
        val rename = ChatEdit.Rename("Updated")
        val writes = ChatWrites { id, edit ->
            dispatches.add(id to edit)
            if (edit == pin) {
                release.await()
                throw IOException("Refused")
            }
        }
        writes.submit(this, "a", pin)
        val first = writes.pending.getValue("a")
        try {
            writes.submit(this, "b", rename)
            val second = writes.pending.getValue("b")
            assertNull(withTimeout(2000) { second.result.await() })
            assertFalse(first.result.isCompleted)
            assertTrue(writes.consume("b", second))
            assertEquals(mapOf("a" to first), writes.pending)
        } finally {
            release.complete(Unit)
        }
        assertEquals("Refused", withTimeout(2000) { first.result.await() }?.message)
        assertTrue(writes.consume("a", first))

        val retry = ChatEdit.Read(false)
        writes.submit(this, "a", retry)
        val replacement = writes.pending.getValue("a")
        assertFalse(writes.consume("a", first))
        assertEquals(replacement, writes.pending["a"])
        assertNull(withTimeout(2000) { replacement.result.await() })
        assertEquals(listOf("a" to pin, "b" to rename, "a" to retry), dispatches)
    }
}
