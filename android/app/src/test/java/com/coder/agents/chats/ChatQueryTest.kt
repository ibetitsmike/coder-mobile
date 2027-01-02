package com.coder.agents.chats

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatQueryTest {
    @Test fun `a full search cannot repeat the first page forever`() {
        assertFalse(ChatQuery(search = "bug").hasMore(50))
    }

    @Test fun `result filters and a search hide the pinned move actions`() {
        assertFalse(ChatQuery().narrowsPins)
        assertTrue(ChatQuery(search = "fix").narrowsPins)
        assertTrue(ChatQuery(ChatFilters(unread = true)).narrowsPins)
        assertTrue(ChatQuery(ChatFilters(prStatuses = listOf(PrStatus.Open))).narrowsPins)
        assertTrue(ChatQuery(ChatFilters(statuses = listOf(ChatStatusOption.Running))).narrowsPins)
        assertTrue(ChatQuery(ChatFilters(sources = listOf(ChatSourceOption.SharedWithMe))).narrowsPins)
        assertFalse(ChatQuery(ChatFilters(archived = true)).narrowsPins)
        assertTrue(ChatQuery(projectId = "p").narrowsPins)
        // The server ranks pin_order per owner across all chats, so a project
        // folder narrows the pins too (docs/06 section 5).
        assertTrue(ChatQuery(ChatFilters(sources = emptyList()), projectId = "p").narrowsPins)
    }

    @Test fun `only the unfiltered active list is saved`() {
        assertTrue(ChatQuery().saved)
        assertFalse(ChatQuery(search = "fix").saved)
        assertFalse(ChatQuery(projectId = "p").saved)
        assertFalse(ChatQuery(ChatFilters(unread = true)).saved)
        assertFalse(ChatQuery(ChatFilters(statuses = listOf(ChatStatusOption.Running))).saved)
        assertFalse(ChatQuery(ChatFilters(sources = listOf(ChatSourceOption.SharedWithMe))).saved)
        assertFalse(ChatQuery(ChatFilters(archived = true)).saved)
    }

    private val origin = "https://coder.example.com".toHttpUrl()

    private fun url(query: ChatQuery, offset: Int = 0) = query.url(origin, offset)

    private fun fixture(name: String) = requireNotNull(javaClass.getResourceAsStream("/$name/captured-local.json"))
        .bufferedReader().use { it.readText() }

    @Test fun `default query matches the web sidebar first page`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse%20source%3Acreated_by_me",
            url(ChatQuery()).toString(),
        )
    }

    @Test fun `unread chip narrows with has_unread and keeps the source term`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse%20has_unread%3Atrue%20source%3Acreated_by_me",
            url(ChatQuery(ChatFilter.Unread.apply(ChatFilters.default))).toString(),
        )
    }

    @Test fun `open pr chip filters on open pull request status`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse%20pr_status%3Aopen%20source%3Acreated_by_me",
            url(ChatQuery(ChatFilter.OpenPr.apply(ChatFilters.default))).toString(),
        )
    }

    @Test fun `working chip expands running with interrupting`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse%20status%3Arunning%2Cinterrupting%20source%3Acreated_by_me",
            url(ChatQuery(ChatFilter.Working.apply(ChatFilters.default))).toString(),
        )
    }

    @Test fun `a project folder keeps project_id and offsets pages`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=50&q=archived%3Afalse%20source%3Acreated_by_me&project_id=p1",
            url(ChatQuery(projectId = "p1"), offset = 50).toString(),
        )
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=100&q=archived%3Afalse%20status%3Arunning%2Cinterrupting%20source%3Acreated_by_me" +
                "&project_id=p2",
            url(ChatQuery(ChatFilter.Working.apply(ChatFilters.default), projectId = "p2"), offset = 100).toString(),
        )
    }

    @Test fun `a negative offset is clamped to zero`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse%20source%3Acreated_by_me",
            url(ChatQuery(), offset = -1).toString(),
        )
    }

    @Test fun `search sends only the search token with the search limit`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50&q=search%3A%22deploy%20script%22",
            url(ChatQuery(search = "deploy script")).toString(),
        )
    }

    @Test fun `search and lists keep the selected project scope`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50&q=archived%3Afalse%20search%3A%22bug%22&project_id=p1",
            url(ChatQuery(ChatFilters(sources = emptyList()), "bug", "p1")).toString(),
        )
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse%20source%3Acreated_by_me&project_id=p1",
            url(ChatQuery(projectId = "p1")).toString(),
        )
    }

    @Test fun `search strips double quotes from the text`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50&q=search%3A%22quoted%20phrase%22",
            url(ChatQuery(search = "quoted \"phrase\"")).toString(),
        )
    }

    @Test fun `text made only of quotes forces an empty result`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50&q=search%3A%22%20%22",
            url(ChatQuery(search = "\"\"\"")).toString(),
        )
    }

    @Test fun `a selected chip becomes an explicit pill in search`() {
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50" +
                "&q=has_unread%3Atrue%20search%3A%22fix%22",
            url(ChatQuery(ChatFilter.Unread.apply(ChatFilters.default), search = "fix")).toString(),
        )
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50" +
                "&q=status%3Arunning%2Cinterrupting%20search%3A%22fix%22",
            url(ChatQuery(ChatFilter.Working.apply(ChatFilters.default), search = "fix")).toString(),
        )
        assertEquals(
            "https://coder.example.com/api/v2/chats?limit=50" +
                "&q=pr_status%3Aopen%20search%3A%22fix%22",
            url(ChatQuery(ChatFilter.OpenPr.apply(ChatFilters.default), search = "fix")).toString(),
        )
    }

    @Test fun `a search keeps every filter that is not the default`() {
        val filters = ChatFilters(archived = true, unread = true, statuses = listOf(ChatStatusOption.Error),
            sources = listOf(ChatSourceOption.SharedWithMe))
        assertEquals("archived:true has_unread:true status:error source:shared_with_me search:\"fix\"",
            url(ChatQuery(filters, search = "fix")).queryParameter("q"))
    }

    @Test fun `the address of a pull request finds its chats`() {
        fun q(text: String) = url(ChatQuery(search = text)).queryParameter("q")
        for (rest in listOf("", "/files", "/", "?w=1", "#issuecomment-5")) {
            assertEquals("diff_url:\"https://github.com/o/r/pull/12\"", q(" https://github.com/o/r/pull/12$rest "))
        }
        assertEquals("diff_url:\"https://gitlab.com/g/s/r/-/merge_requests/3\"", q("https://gitlab.com/g/s/r/-/merge_requests/3/diffs"))
        for (text in listOf("https://github.com/o/r", "https://github.com/o/r/pull/12abc", "fix https://github.com/o/r/pull/12")) {
            assertEquals("search:\"$text\"", q(text))
        }
        assertFalse(ChatQuery(search = "https://github.com/o/r/pull/12").searchesText)
        assertTrue(ChatQuery(search = "fix").searchesText)
        assertFalse(ChatQuery(search = "\"").searchesText)
        assertTrue(ChatQuery(search = "fix").cut(50))
        assertFalse(ChatQuery(search = "fix").cut(49))
        assertFalse(ChatQuery().cut(50))
    }

    @Test fun `blank search falls back to the list query`() {
        assertEquals(
            url(ChatQuery()).toString(),
            url(ChatQuery(search = "   ")).toString(),
        )
    }

    @Test fun `offset is not sent while searching`() {
        val url = url(ChatQuery(search = "deploy"), offset = 100)
        assertEquals(null, url.queryParameter("offset"))
        assertEquals("50", url.queryParameter("limit"))
    }

    @Test fun `has more follows the fifty row page rule`() {
        assertTrue(ChatQuery().hasMore(50))
        assertTrue(ChatQuery().hasMore(51))
        assertFalse(ChatQuery().hasMore(49))
        assertFalse(ChatQuery().hasMore(0))
    }

    @Test fun `projects come from the experimental projects endpoint`() {
        assertEquals(
            "https://coder.example.com/api/experimental/chats/projects",
            projectsUrl(origin).toString(),
        )
        assertEquals(
            "https://other.example.org/api/experimental/chats/projects",
            projectsUrl("https://other.example.org/".toHttpUrl()).toString(),
        )
    }

    @Test fun `decodes project id name and organization`() {
        val projects = decodeProjects(JSONObject(fixture("chat-projects")).getJSONArray("body").toString())
        assertEquals(2, projects.size)
        assertEquals(
            listOf(
                ChatProject("10000029-0000-4000-8000-000000000041", "Maintainer", "10000035-0000-4000-8000-000000000053",
                    icon = "/emojis/1f6e0.png", owner = "10000023-0000-4000-8000-000000000035",
                    description = "[redacted 108 chars]", update = true, delete = true, share = true),
                ChatProject("10000021-0000-4000-8000-000000000033", "Web app", "10000035-0000-4000-8000-000000000053",
                    owner = "10000023-0000-4000-8000-000000000035", update = true, delete = true, share = true),
            ),
            projects,
        )
    }

    @Test fun `permissions default to none and follow the server's flags`() {
        val rows = decodeProjects(
            """[{"id":"p1","name":"Alpha","permissions":{"update":true,"delete":false,"share":true}},
                {"id":"p2","name":"Beta","permissions":{}},
                {"id":"p3","name":"Gamma"}]""".trimIndent(),
        )
        assertEquals(listOf(true, false, false), rows.map { it.update })
        assertEquals(listOf(false, false, false), rows.map { it.delete })
        assertEquals(listOf(true, false, false), rows.map { it.share })
    }

    @Test fun `project decoding needs both id and name`() {
        val rows = decodeProjects(
            """[{"id":"p1","name":"Alpha","organization_id":"o1"},
                {"id":"p2","name":"Beta","description":"d"}]""",
        )
        assertEquals(listOf("p1", "p2"), rows.map { it.id })
        assertEquals(listOf("Alpha", "Beta"), rows.map { it.name })

        assertThrows(JSONException::class.java) {
            decodeProjects("""[{"id":"p1"}]""")
        }
        assertThrows(JSONException::class.java) {
            decodeProjects("""[{"name":"No id"}]""")
        }
        assertThrows(JSONException::class.java) {
            decodeProjects("""[{"id":"p1","name":null}]""")
        }
    }

    @Test fun `decodes project icons only as nonblank strings`() {
        val rows = decodeProjects(
            """[{"id":"p1","name":"Alpha","icon":"/emojis/1f6e0.png"},
                {"id":"p2","name":"Beta","icon":"/icon/github.svg?blackWithColor"},
                {"id":"p3","name":"Gamma","icon":"https://pics.example.org/i.svg"},
                {"id":"p4","name":"Delta","icon":""},
                {"id":"p5","name":"Epsilon"},
                {"id":"p6","name":"Zeta","icon":42},
                {"id":"p7","name":"Eta","icon":null},
                {"id":"p8","name":"Theta","icon":"   "}]""".trimIndent(),
        )
        assertEquals(
            listOf("/emojis/1f6e0.png", "/icon/github.svg?blackWithColor", "https://pics.example.org/i.svg"),
            rows.take(3).map { it.icon },
        )
        assertEquals(listOf(null, null, null, null, null), rows.drop(3).map { it.icon })
    }

    @Test fun `rejects the capture envelope`() {
        assertThrows(JSONException::class.java) { decodeProjects(fixture("chat-projects")) }
    }
}
