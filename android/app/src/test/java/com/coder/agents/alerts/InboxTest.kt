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
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.junit.Assert.*
import org.junit.Test

class InboxTest {
    private val root = "https://coder.example.com:8443/"
    private val api = InboxRequests(root.toHttpUrl())
    private val url = root + "api/v2/notifications/inbox"

    @Test fun requests() {
        assertEquals(url, api.list().toString())
        assertEquals("$url?starting_before=a%26b", api.list("a&b").toString())
        assertEquals("$url/watch?read_status=unread", api.watch.toString())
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

    private var readStatus = 200
    private var writeStatus = 200
    private fun model(open: Boolean = true) = InboxModel(testSession { request ->
        val body = when {
            request.url.encodedPath.endsWith("/read-status") -> """{"notification":${row(1, true)},"unread_count":1}"""
            request.url.queryParameter("starting_before") != null -> """{"notifications":[${row(3)}],"unread_count":2}"""
            else -> """{"notifications":[${row(1)},${row(2)}],"unread_count":2}"""
        }
        answer(request, if (request.url.encodedPath == "/token") 400 else if (request.method == "GET") readStatus else writeStatus, body)
    }, socketFactory(mapOf("/watch" to { listener ->
        if (open) openSocket(listener, "not json", """{"notification":${row(0)},"unread_count":3}""")
        listener.onFailure(TestSocket(Request.Builder().url(root).build()), IOException(), null)
    })))

    @Test fun `the connection loads the list and adds live notifications`() = runBlocking {
        val model = model()
        model.watch()
        assertEquals(listOf("0", "1", "2"), model.inbox!!.items.map { it.id })
        assertEquals(3, model.inbox!!.unread)
        assertTrue(model.disconnected)
        assertNull(model.error)
    }

    @Test fun `the list loads without a connection and a failure keeps the last one`() = runBlocking {
        val model = model(open = false)
        model.watch()
        assertEquals(2, model.inbox!!.items.size)
        readStatus = 500
        model.watch()
        assertEquals(R.string.inbox_error, model.error)
        assertEquals(2, model.inbox!!.items.size)
        model.more()
        assertEquals(R.string.inbox_more_error, model.error)
        readStatus = 200
        model.more()
        assertEquals(listOf("1", "2", "3"), model.inbox!!.items.map { it.id })
        assertNull(model.error)
    }

    @Test fun `only a confirmed mark changes the list`() {
        val model = model(open = false)
        runBlocking { model.watch() }
        writeStatus = 500
        runBlocking { model.mark("1") }
        assertEquals(R.string.inbox_mark_error, model.error)
        writeStatus = 401
        assertThrows(SessionExpired::class.java) { runBlocking { model.markAll() } }
        assertNull(model.error)
        assertFalse(model.busy)
        assertEquals(2, model.inbox!!.unread)
    }

    @Test fun `marks show from their answers`() = runBlocking {
        val model = model(open = false)
        model.watch()
        model.mark("1")
        assertEquals(listOf(false, true), model.inbox!!.items.map { it.unread })
        assertEquals(1, model.inbox!!.unread)
        model.markAll()
        assertEquals(0, model.inbox!!.unread)
    }
}
