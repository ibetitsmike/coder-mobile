package com.coder.agents.conversation

import com.coder.agents.auth.SessionExpired
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ConversationRequestsTest {
    private val origin = "https://coder.example.com:8443/".toHttpUrl()
    private val requests = ConversationRequests(origin, "chat-1")
    private val path = "https://coder.example.com:8443/api/v2/chats/chat-1"

    @Test fun `only a seeded stream can open and it keeps the origin and chat ID`() {
        assertEquals(path, requests.chat.toString())
        assertEquals("$path/stream?snapshot_version=23", requests.stream(23).toString())
        assertEquals("https://coder.example.com:8443/api/v2/users/me/preferences", requests.preferences.toString())
        assertThrows(IllegalArgumentException::class.java) { requests.stream(0) }
        for (id in listOf("", "..", ".", "a/b", "a?b", "a#b", "a\\b")) {
            assertThrows(IllegalArgumentException::class.java) { ConversationRequests(origin, id) }
        }
    }

    @Test fun `newest and older pages differ only by the cursor`() = runBlocking {
        val seen = mutableListOf<String>()
        for (id in listOf(null, 792284L)) {
            requests.page(id) { url -> seen.add(url.toString()); ReplayFixtures.page("turn-tools").toString() }
        }
        assertEquals(listOf("$path/messages?limit=50", "$path/messages?before_id=792284&limit=50"), seen)
    }

    private fun page(first: Long, count: Int) = JSONObject().put("messages", JSONArray().also { rows ->
        repeat(count) { rows.put(JSONObject().put("id", first - it)) }
    }).put("turn_start_id", 3).put("has_more", true).put("snapshot_version", 12)

    @Test fun `fill keeps original metadata and includes the prompt with exclusive cursors`() = runBlocking {
        val seen = mutableListOf<String>()
        val result = requests.page { url ->
            seen.add(url.query!!)
            if (seen.size == 1) page(6, 2).toString()
            else page(4, 2).put("has_more", false).put("snapshot_version", 0).toString()
        }
        assertEquals(listOf("limit=50", "before_id=5&after_id=2&limit=200"), seen)
        assertTrue(result.getBoolean("has_more"))
        assertEquals(12, result.getInt("snapshot_version"))
        assertEquals(3, result.getJSONArray("messages").getJSONObject(3).getInt("id"))
    }

    @Test fun `large turn stops at a thousand rows and shrinks its final request`() = runBlocking {
        val limits = mutableListOf<Int>()
        val result = requests.page { url ->
            val first = (url.queryParameter("before_id")?.toLong() ?: 2001L) - 1
            val limit = url.queryParameter("limit")!!.toInt()
            limits.add(limit)
            page(first, limit).toString()
        }
        assertEquals(listOf(50, 200, 200, 200, 200, 150), limits)
        assertEquals(1000, result.getJSONArray("messages").length())
    }

    @Test fun `failed empty and repeated fills stop without losing the seed`() = runBlocking {
        for (kind in listOf("failure", "empty", "same")) {
            var calls = 0
            val result = requests.page {
                when {
                    ++calls == 1 -> page(8, 2).toString()
                    kind == "failure" -> throw IOException()
                    kind == "empty" -> page(6, 0).toString()
                    else -> page(8, 2).toString()
                }
            }
            assertEquals(2, calls)
            assertEquals(2, result.getJSONArray("messages").length())
        }
    }

    @Test fun `first page failures cancellation and expired sessions are not swallowed`() {
        assertThrows(IOException::class.java) { runBlocking { requests.page { throw IOException() } } }
        for (cause in listOf(SessionExpired(), CancellationException())) {
            assertThrows(cause.javaClass) {
                runBlocking { requests.page { if (it.queryParameter("before_id") == null) page(8, 2).toString() else throw cause } }
            }
        }
    }
}
