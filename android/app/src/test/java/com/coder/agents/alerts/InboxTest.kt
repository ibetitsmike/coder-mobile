package com.coder.agents.alerts

import com.coder.agents.R
import com.coder.agents.TestSocket
import com.coder.agents.answer
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.assertBody
import com.coder.agents.openSocket
import com.coder.agents.socketFactory
import com.coder.agents.testSession
import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.WebSocketListener
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class InboxTest {
    private val root = "https://coder.example.com:8443/"
    private val api = InboxRequests(root.toHttpUrl())
    private val url = root + "api/v2/notifications/inbox"

    @Test fun requests() {
        assertEquals(url, api.list().toString())
        assertEquals("$url?starting_before=a%26b", api.list("a&b").toString())
        assertEquals("$url/watch?read_status=unread", api.watch.toString())
        assertEquals("$url?templates=$agentMessageTemplate", api.messages.toString())
        assertEquals(setOf("templates"), api.messages.queryParameterNames)
        val mark = api.mark("a")
        assertEquals("PUT", mark.method)
        assertEquals("$url/a/read-status", mark.url.toString())
        mark.assertBody("""{"is_read":true}""")
        assertThrows(IllegalArgumentException::class.java) { api.mark("..") }
        val all = api.markAll()
        assertEquals("PUT", all.method)
        assertEquals("$url/mark-all-as-read", all.url.toString())
        assertEquals(0L, all.body!!.contentLength())
    }

    private fun row(id: Int, read: Boolean = false) = """{"id":"$id","created_at":"2026-01-02T03:04:05Z",
        "content":"Updated", "read_at":${if (read) "\"2026-01-03T00:00:00Z\"" else "null"}, "actions":[
        {"label":"Open","url":"/settings"},{"label":"Bad","url":"javascript:alert(1)"},
        {"label":"Bad","url":"https://user@other.example.com/"},{"label":"Docs","url":"https://example.com/"}]}"""

    @Test fun `live updates do not break pagination or duplicate notifications`() {
        val page = api.page("""{"notifications":[${(1..25).joinToString { row(it) }}],"unread_count":30}""")
        assertTrue(page.more)
        val live = api.update("""{"notification":${row(0)},"unread_count":31}""")
        assertEquals(listOf(root + "settings", "https://example.com/"), live.item.actions.map { it.url.toString() })
        val current = page.receive(live).receive(live)
        assertTrue(current.more)
        assertEquals("0", current.items.first().id)
        val older = current.append(api.page("""{"notifications":[${row(25)},${row(26)}],"unread_count":31}"""))
        assertFalse(older.more)
        assertEquals(27, older.items.size)
        val read = older.marked(api.update("""{"notification":${row(1, true)},"unread_count":30}"""))
        assertEquals(30, read.unread)
        assertFalse(read.items[1].unread)
        assertTrue(read.items[0].unread)
        assertTrue(read.markedAll().items.none { it.unread })
        assertEquals(0, read.markedAll().unread)
    }

    @Test fun `a newest page keeps the older pages only when it reaches them`() {
        fun page(ids: IntRange) = api.page("""{"notifications":[${ids.joinToString { row(it) }}],"unread_count":9}""")
        val loaded = page(11..35).append(page(36..40))
        val renewed = loaded.renew(page(5..29))
        assertEquals((5..40).map { "$it" }, renewed.items.map { it.id })
        assertFalse(renewed.more)
        assertEquals(page(50..74), loaded.renew(page(50..74)))
        assertTrue(page(11..35).renew(page(11..35)).more)
        assertEquals(page(1..2), page(1..1).renew(page(1..2)))
    }

    @Test fun `message rows decode title and template`() {
        val parsed = api.page("""{"notifications":[{"id":"1","created_at":"2026-01-02T03:04:05Z",
            "content":"Body","title":"**Title**","template_id":"$agentMessageTemplate","read_at":null,"actions":[]}],
            "unread_count":1}""")
        assertEquals("**Title**", parsed.items.single().title)
        assertEquals(agentMessageTemplate, parsed.items.single().template)
        assertTrue(parsed.items.single().message)
        assertFalse(parsed.items.single().copy(template = "other").message)
    }

    private var readStatus = 200
    private var writeStatus = 200
    private var reads = 0
    private var open: (WebSocketListener) -> Unit = { it.drop() }
    private fun WebSocketListener.drop() = onFailure(TestSocket(Request.Builder().url(root).build()), IOException(), null)
    private val delivered = mutableListOf<Pair<List<String>, Boolean>>()
    private val model = InboxModel(testSession(ownThread = true) { request ->
        val body = when {
            request.url.encodedPath.endsWith("/read-status") -> """{"notification":${row(1, true)},"unread_count":1}"""
            request.url.queryParameter("starting_before") != null -> """{"notifications":[${row(3)}],"unread_count":2}"""
            else -> """{"notifications":[${row(1)},${row(2)}],"unread_count":2}""".also { reads++ }
        }
        answer(request, if (request.url.encodedPath == "/token") 400 else if (request.method == "GET") readStatus else writeStatus, body)
    }, socketFactory(mapOf("/watch" to { open(it) })), onItems = { items, live ->
        delivered += items.map { it.id } to live
    })

    private val items get() = model.inbox!!.items.map { it.id }

    private fun TestScope.start() = backgroundScope.launch { model.watch() }.also { runCurrent() }

    @Test fun `the connection loads the list, adds live notifications and reads again after it returns`() = runTest {
        lateinit var socket: WebSocketListener
        open = { socket = it; openSocket(it, "not json", """{"notification":${row(0)},"unread_count":3}""") }
        start()
        assertEquals(listOf("0", "1", "2"), items)
        assertEquals(3, model.inbox!!.unread)
        assertEquals(1, reads)
        open = { openSocket(it) }
        socket.drop()
        advanceTimeBy(2_000)
        assertEquals(2, reads)
        assertEquals(2, model.inbox!!.unread)
        advanceTimeBy(60_000)
        assertFalse(model.disconnected)
        assertNull(model.error)
    }

    @Test fun `only a lasting outage shows, and the list loads without a connection`() = runTest {
        start()
        assertEquals(listOf("1", "2"), items)
        advanceTimeBy(29_000)
        assertFalse(model.disconnected)
        advanceTimeBy(2_000)
        assertTrue(model.disconnected)
        assertEquals(1, reads)
        open = { openSocket(it) }
        advanceTimeBy(11_000)
        assertFalse(model.disconnected)
        assertEquals(2, reads)
    }

    @Test fun `a list that cannot load is an error only while there is none`() = runTest {
        readStatus = 500
        open = { openSocket(it) }
        start()
        assertEquals(R.string.inbox_error, model.error)
        readStatus = 200
        advanceTimeBy(5_000)
        assertNull(model.error)
        assertEquals(2, items.size)
    }

    @Test fun `a server that connects but cannot answer keeps the list`() = runTest {
        val first = start()
        readStatus = 500
        open = { openSocket(it) }
        advanceTimeBy(20_000)
        assertNull(model.error)
        assertEquals(2, items.size)
        advanceTimeBy(20_000)
        assertTrue(model.disconnected)
        first.cancel()
        model.more()
        assertEquals(R.string.inbox_more_error, model.error)
        readStatus = 200
        model.more()
        assertEquals(listOf("1", "2", "3"), items)
        assertNull(model.error)
    }

    @Test fun `only a confirmed mark changes the list`() = runTest {
        start()
        writeStatus = 500
        model.mark("1")
        assertEquals(R.string.inbox_mark_error, model.error)
        writeStatus = 401
        assertTrue(runCatching { model.markAll() }.exceptionOrNull() is SessionExpired)
        assertNull(model.error)
        assertFalse(model.busy)
        assertEquals(2, model.inbox!!.unread)
    }

    @Test fun `marks show from their answers`() = runTest {
        start()
        model.mark("1")
        assertEquals(listOf(false, true), model.inbox!!.items.map { it.unread })
        assertEquals(1, model.inbox!!.unread)
        model.markAll()
        assertEquals(0, model.inbox!!.unread)
    }

    @Test fun `only newest pages and watch frames report items`() = runTest {
        open = {
            openSocket(it, """{"notification":${row(0)},"unread_count":3}""")
        }
        start()
        assertEquals(listOf(listOf("1", "2") to false, listOf("0") to true), delivered)
        model.more()
        model.mark("1")
        model.markAll()
        assertEquals(2, delivered.size)
    }

}
