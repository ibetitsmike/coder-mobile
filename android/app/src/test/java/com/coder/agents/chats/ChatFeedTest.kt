package com.coder.agents.chats

import java.io.IOException
import java.net.ConnectException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatFeedTest {
    private val first = List(50) { ChatSummary("$it", "Title $it", "running", Instant.EPOCH) }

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
            feed.more()
            feed.more()
            assertEquals(50, offsets.receive())
            assertNull(feed.nextOffset)
            assertEquals(51, feed.rows!!.size)
            feed.refresh()
            assertEquals(0, offsets.receive())
            assertEquals(50, offsets.receive())
            assertEquals(51, feed.rows!!.size)
        }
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
        val feed = ChatFeed(ChatQuery(ChatFilter.Unread)) { page.await() }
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
        val query = ChatQuery(ChatFilter.Unread, projectId = "p")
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
