package com.coder.agents.chats

import com.coder.agents.auth.Account
import com.coder.agents.auth.Tokens
import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AttentionSnapshotTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private fun page(ids: IntRange) = JSONArray().apply {
        for (id in ids) put(JSONObject().put("id", "chat-$id").put("title", "Title $id").put("status", "requires_action")
            .put("owner_id", "me").put("updated_at", "2026-06-01T00:00:00Z").put("last_turn_summary", "private"))
    }.toString()

    @Test fun `attention query counts past the first page without copying chat history to the snapshot`() = runBlocking {
        val offsets = mutableListOf<Int>()
        val rows = loadAttention(origin, "me") { url ->
            assertEquals("/api/v2/chats", url.encodedPath)
            assertEquals("50", url.queryParameter("limit"))
            val query = url.queryParameter("q").orEmpty()
            if ("status:waiting" in query) {
                assertEquals("archived:false status:waiting source:created_by_me", query)
                "[]"
            } else {
                assertEquals("archived:false status:requires_action,running,interrupting,error source:created_by_me", query)
                offsets.add(url.queryParameter("offset")!!.toInt())
                if (offsets.size == 1) page(1..50) else page(50..54)
            }
        }
        assertEquals(listOf(0, 50), offsets)
        val snapshot = AttentionSnapshot.create("scope", origin.host, rows)
        assertEquals(54, snapshot.needsYou)
        assertEquals(listOf("chat-1", "chat-2", "chat-3"), snapshot.items.map { it.id })
        assertFalse("private" in snapshot.toString())
        assertFalse("Title 4" in snapshot.toString())
    }

    @Test fun `a repeated full page cannot loop or publish a partial count`() {
        var calls = 0
        assertThrows(IOException::class.java) {
            runBlocking { loadAttention(origin, "me") { check(++calls <= 2); page(1..50) } }
        }
        assertEquals(2, calls)
    }

    @Test fun `attention loading stops after twenty full pages`() = runBlocking {
        var activeCalls = 0
        var waitingCalls = 0
        val rows = loadAttention(origin, "me") { url ->
            if ("status:waiting" in url.queryParameter("q").orEmpty()) {
                waitingCalls++
                "[]"
            } else {
                activeCalls++
                page((activeCalls - 1) * 50 + 1..activeCalls * 50)
            }
        }
        assertEquals(20, activeCalls)
        assertEquals(1, waitingCalls)
        assertEquals(1_000, rows.size)
        assertEquals("chat-1", rows.first().id)
        assertEquals("chat-1000", rows.last().id)
    }

    @Test fun `answer waits are counted and a failed waiting read keeps active rows`() = runBlocking {
        val active = page(1..1)
        val waiting = JSONArray().apply {
            put(JSONObject().put("id", "chat-2").put("title", "Title 2").put("status", "waiting")
                .put("owner_id", "me").put("updated_at", "2026-06-01T00:00:00Z")
                .put("fork_activity", JSONObject().put("waits_for_answer", true)))
            put(JSONObject().put("id", "chat-3").put("title", "Title 3").put("status", "waiting")
                .put("owner_id", "me").put("updated_at", "2026-06-01T00:00:00Z"))
        }.toString()
        val rows = loadAttention(origin, "me") { url ->
            if ("status:waiting" in url.queryParameter("q").orEmpty()) waiting else active
        }
        val snapshot = AttentionSnapshot.create("scope", origin.host, rows)
        assertEquals(2, snapshot.needsYou)
        assertEquals(listOf("chat-1", "chat-2"), snapshot.items.map { it.id })
        assertTrue(snapshot.items.all { it.status == ChatStatus.RequiresAction })

        val withoutWaiting = loadAttention(origin, "me") { url ->
            if ("status:waiting" in url.queryParameter("q").orEmpty()) throw IOException() else active
        }
        assertEquals(1, AttentionSnapshot.create("scope", origin.host, withoutWaiting).needsYou)
    }

    @Test fun `a snapshot is fresh from its update moment until exactly thirty minutes pass`() {
        val snapshot = AttentionSnapshot("scope", "host", 1_000_000L, 0, emptyList())
        assertTrue(snapshot.isFresh(snapshot.updated))
        assertTrue(snapshot.isFresh(snapshot.updated + 1_799_999L))
        assertFalse(snapshot.isFresh(snapshot.updated + 1_800_000L))
        assertFalse(snapshot.isFresh(snapshot.updated - 1L))
    }

    @Test fun `the snapshot keeps every chat that waits and the time before the first request`() = runBlocking {
        fun row(id: String, status: String, unread: Boolean = true) = JSONObject().put("id", id).put("title", "Title $id")
            .put("status", status).put("owner_id", "me").put("updated_at", "2026-06-01T00:00:00Z").put("has_unread", unread)
        val active = JSONArray().put(row("a", "requires_action")).put(row("b", "error", unread = false)).put(row("c", "running"))
        val idle = JSONArray().put(row("d", "waiting", unread = false)
            .put("children", JSONArray().put(row("e", "requires_action").put("parent_chat_id", "d")))).put(row("f", "waiting"))
        val account = Account(origin, "client", origin, origin, "me", "me", Tokens("access", "refresh"))
        var asked = Long.MAX_VALUE
        val snapshot = loadAttentionSnapshot(account) { url ->
            asked = minOf(asked, System.currentTimeMillis())
            (if ("status:waiting" in url.queryParameter("q").orEmpty()) idle else active).toString()
        }
        assertEquals(listOf(WaitingChat("a", "a", true), WaitingChat("b", "b", false), WaitingChat("d", "e", true)), snapshot.waiting)
        assertEquals(listOf("a", "c", "b"), snapshot.items.map { it.id })
        assertEquals(1, snapshot.needsYou)
        assertTrue(snapshot.updated <= asked)
    }

    @Test fun `a launcher route follows a visible row not its position or another account`() = runBlocking {
        val rows = loadAttention(origin, "me") { page(1..3) }
        val first = AttentionSnapshot.create("scope", origin.host, rows)
        val route = first.items.first().route
        assertFalse(route.contains("chat-1"))
        val next = AttentionSnapshot.create("scope", origin.host, rows.reversed())
        assertEquals("chat-1", next.resolve("scope", route))
        assertNull(next.resolve("other", route))
        assertNull(next.resolve("scope", "chat-1"))
        val other = AttentionSnapshot.create("other", origin.host, rows)
        assertNull(other.resolve("other", route))
        val empty = AttentionSnapshot.create("scope", origin.host, emptyList())
        assertEquals(0, empty.needsYou)
        assertNull(empty.resolve("scope", route))
    }
}
