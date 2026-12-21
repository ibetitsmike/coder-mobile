package com.coder.agents.workspaces

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.assertBody
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class WorkspaceLookupTest {
    private val api = WorkspaceRequests("https://coder.example.com".toHttpUrl())

    @Test fun `feed requests owner pages at raw offsets and applies links only to the requested rows`() = runBlocking {
        val queries = mutableListOf<String?>()
        val feed = api.feed(WorkspaceQuery()) { request ->
            when (request.url.encodedPath) {
                "/api/v2/workspaces" -> {
                    assertEquals("GET", request.method)
                    queries.add(request.url.query)
                    val ids = if (queries.size == 1) 1..25 else 26..26
                    val rows = ids.joinToString { id ->
                        """{"id":"w$id","name":"dev$id","owner_id":"u","owner_name":"user","template_id":"t",
                            "template_name":"Linux","latest_build":{"id":"b$id","workspace_id":"w$id"}}"""
                    }
                    """{"workspaces":[$rows],"count":26}"""
                }
                "/api/v2/authcheck" -> """{"createChat":true}"""
                "/api/v2/chats/by-workspace" -> if (queries.size == 1) "{}" else """{"w1":"unexpected","w26":"linked"}"""
                else -> error(request.url.encodedPath)
            }
        }
        val job = launch { feed.run() }
        withTimeout(3000) {
            while (feed.page == null) delay(1)
            feed.more()
            while (feed.nextOffset != null) delay(1)
        }
        assertEquals(listOf("q=owner:me&limit=25&offset=0", "q=owner:me&limit=25&offset=25"), queries)
        assertEquals(listOf("linked"), feed.page!!.rows.mapNotNull { it.chatId })
        assertEquals("linked", feed.page!!.rows.last().chatId)
        job.cancelAndJoin()
    }

    @Test fun `no lookup for empty pages or missing chat creation permission`() = runBlocking {
        assertTrue(api.links(emptyList()) { error("Empty page") }!!.isEmpty())
        for (access in listOf("false", "null", "\"true\"")) {
            assertNull(api.links(listOf("w")) { request ->
                assertEquals("/api/v2/authcheck", request.url.encodedPath)
                """{"createChat":$access}"""
            })
        }
        assertNull(api.links(listOf("w")) { throw HttpFailure(403) })
    }

    @Test fun `a multi-page refresh authorizes once and a failed optional batch does not hide other links`() = runBlocking {
        val ids = (1..52).map { "w$it" }
        val batches = mutableListOf<List<String>>()
        var checks = 0
        val links = api.links(ids) { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    assertEquals("POST", request.method)
                    checks++
                    """{"createChat":true}"""
                }
                "/api/v2/chats/by-workspace" -> {
                    assertEquals("GET", request.method)
                    val batch = request.url.queryParameter("workspace_ids")!!.split(',')
                    batches.add(batch)
                    if (batches.size == 2) throw HttpFailure(503)
                    """{"${batch.first()}":"chat${batches.size}"}"""
                }
                else -> error(request.url.encodedPath)
            }
        }
        assertEquals(1, checks)
        assertEquals(ids.chunked(25), batches)
        assertEquals(mapOf("w1" to "chat1", "w51" to "chat3"), links)
    }

    @Test fun `the latest link is optional but session errors still escape`() {
        fun load(lookup: () -> String) = runBlocking {
            api.links(listOf("w")) { request ->
                when (request.url.encodedPath) {
                    "/api/v2/authcheck" -> {
                        request.assertBody("""{"checks":{"createChat":{"object":{"resource_type":"chat","owner_id":"me","any_org":true},"action":"create"}}}""")
                        """{"createChat":true}"""
                    }
                    "/api/v2/chats/by-workspace" -> {
                        assertEquals("workspace_ids=w", request.url.query)
                        lookup()
                    }
                    else -> error(request.url.encodedPath)
                }
            }?.get("w")
        }
        assertEquals("chat", load { """{"w":"chat"}""" })
        assertNull(load { throw HttpFailure(503) })
        assertNull(load { "[]" })
        assertThrows(SessionExpired::class.java) { load { throw SessionExpired() } }
    }
}
