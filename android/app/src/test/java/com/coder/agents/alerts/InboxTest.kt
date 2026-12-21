package com.coder.agents.alerts

import com.coder.agents.conversation.assertBody
import okhttp3.HttpUrl.Companion.toHttpUrl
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
}
