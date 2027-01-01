package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import java.time.Instant
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ProjectsTest {
    private val origin = "https://coder.example.com".toHttpUrl()

    @Test fun `the create request posts the name, description and icon`() {
        val request = origin.projectCreate("org-a", "Name", "Desc", "/emojis/1f44b.png")
        assertEquals("POST", request.method)
        assertEquals("/api/experimental/organizations/org-a/chats/projects", request.url.encodedPath)
        val body = JSONObject(Buffer().apply { request.body!!.writeTo(this) }.readUtf8())
        assertEquals("Name", body.getString("name"))
        assertEquals("Desc", body.getString("description"))
        assertEquals("/emojis/1f44b.png", body.getString("icon"))
    }

    @Test fun `the update request patches all three values including the unchanged ones`() {
        val request = origin.projectUpdate("org-a", "p-1", "Name", "", "/icon/aider.svg")
        assertEquals("PATCH", request.method)
        assertEquals("/api/experimental/organizations/org-a/chats/projects/p-1", request.url.encodedPath)
        val body = JSONObject(Buffer().apply { request.body!!.writeTo(this) }.readUtf8())
        assertEquals("Name", body.getString("name"))
        assertEquals("", body.getString("description"))
        assertEquals("/icon/aider.svg", body.getString("icon"))
    }

    @Test fun `the delete request targets the project and sends no body`() {
        val request = origin.projectDelete("org-a", "p-1")
        assertEquals("DELETE", request.method)
        assertEquals("/api/experimental/organizations/org-a/chats/projects/p-1", request.url.encodedPath)
        assertTrue(request.body == null || request.body!!.contentLength() == 0L)
    }

    @Test fun `write requests reject a broken resource id`() {
        assertThrows(IllegalArgumentException::class.java) { origin.projectCreate("a/b", "Name", "", "") }
        assertThrows(IllegalArgumentException::class.java) { origin.projectDelete("org-a", "../etc") }
    }

    @Test fun `decodeProjects reads every field and fills what a server omits`() {
        val projects = decodeProjects(
            """[{"id":"p","name":"Platform API","organization_id":"org","icon":"/icon/p.svg",
                "owner_id":"9d2e2e42-7cb1-57e5-90c6-d2a98de60c49","description":"coderd endpoints",
                "member_count":3,"group_count":1,"shared_with_everyone":true},
               {"id":"q","name":"Docs"}]""",
        )
        assertEquals(2, projects.size)
        val full = projects[0]
        assertEquals("p", full.id)
        assertEquals("Platform API", full.name)
        assertEquals("org", full.organization)
        assertEquals("/icon/p.svg", full.icon)
        assertEquals("9d2e2e42-7cb1-57e5-90c6-d2a98de60c49", full.owner)
        assertEquals("coderd endpoints", full.description)
        assertEquals(3, full.memberCount)
        assertEquals(1, full.groupCount)
        assertTrue(full.sharedWithEveryone)
        assertFalse(full.ownerOnly)
        val bare = projects[1]
        assertNullFields(bare)
        assertFalse(bare.ownerOnly)
    }

    private fun assertNullFields(project: ChatProject) {
        assertEquals(null, project.organization)
        assertEquals(null, project.icon)
        assertEquals(null, project.owner)
        assertEquals("", project.description)
        assertEquals(0, project.memberCount)
        assertEquals(0, project.groupCount)
        assertFalse(project.sharedWithEveryone)
    }

    @Test fun `decodeSummaries reads the fields and defaults the missing ones`() {
        val summaries = decodeSummaries(
            """[{"project_id":"p","pinned":true,"pin_order":2,"own_chat_count":4,
                "own_unread_count":1,"own_running":true,"own_needs_attention":false,
                "last_activity_at":"2026-01-02T03:04:05Z"},
               {"project_id":"q"}]""",
        )
        assertEquals(
            ProjectSummary("p", pinned = true, pinOrder = 2, ownChatCount = 4, ownUnreadCount = 1,
                ownRunning = true, lastActivityAt = Instant.parse("2026-01-02T03:04:05Z")),
            summaries[0],
        )
        assertEquals(ProjectSummary("q"), summaries[1])
    }

    @Test fun `decodeSummaries ignores a broken timestamp`() {
        val summaries = decodeSummaries("""[{"project_id":"p","last_activity_at":"yesterday"}]""")
        assertEquals(null, summaries[0].lastActivityAt)
    }

    @Test fun `an in-flight unpin stays hidden in fresh summaries`() {
        val summaries = listOf(ProjectSummary("p", pinned = true, pinOrder = 1), ProjectSummary("q"))
        assertEquals(listOf(ProjectSummary("p"), ProjectSummary("q")), summaries.maskingUnpins(setOf("p")))
        assertEquals(summaries, summaries.maskingUnpins(emptySet()))
    }

    @Test fun `pinned ids come back lowest pin order first`() {
        val summaries = listOf(
            ProjectSummary("r", pinned = true, pinOrder = 2),
            ProjectSummary("p", pinned = true, pinOrder = 1),
            ProjectSummary("q", pinned = false, pinOrder = 5),
        )
        assertEquals(listOf("p", "r"), summaries.pinnedIDs())
    }

    @Test fun `a project folder sends only archived false with its project and keeps pin ranks`() {
        val query = ChatQuery(ChatFilters(sources = emptyList()), projectId = "p")
        assertEquals(
            "https://coder.example.com/api/v2/chats" +
                "?limit=50&offset=0&q=archived%3Afalse&project_id=p",
            query.url(origin, 0).toString(),
        )
        assertTrue(query.narrowsPins)
    }

    @Test fun `sections lead with pins in order then others by activity and name`() {
        val projects = listOf(
            ChatProject("p", "Platform API", "org", owner = "me"),
            ChatProject("r", "Reliability", "org", owner = "me"),
            ChatProject("d", "Dashboard", "org", owner = "me"),
            ChatProject("s", "Docs", "org", owner = "priya"),
        )
        val day = Instant.parse("2026-01-02T00:00:00Z")
        val summaries = listOf(
            ProjectSummary("d", ownChatCount = 1, lastActivityAt = day),
            ProjectSummary("r", ownChatCount = 2, lastActivityAt = day.plusSeconds(60)),
            ProjectSummary("p", pinned = true, pinOrder = 2),
            ProjectSummary("q", pinned = true, pinOrder = 1),
        )
        val yours = projectSections(projects, summaries, ProjectTab.Yours, "me")
        assertEquals(listOf(true, false), yours.map { it.pinned })
        assertEquals(listOf("p"), yours[0].rows.map { it.project.id })
        assertEquals(listOf("r", "d"), yours[1].rows.map { it.project.id })
        val shared = projectSections(projects, summaries, ProjectTab.Shared, "me")
        assertEquals(listOf("s"), shared.single().rows.map { it.project.id })
    }

    @Test fun `without summaries the rows sort by name and use the loaded marks`() {
        val projects = listOf(
            ChatProject("r", "Reliability", "org", owner = "me"),
            ChatProject("d", "Dashboard", "org", owner = "me"),
        )
        val loaded = mapOf("d" to ProjectActivity(ProjectActivityKind.Unread, 2))
        val sections = projectSections(projects, null, ProjectTab.Yours, "me", loaded)
        val rows = sections.single().rows
        assertEquals(listOf("d", "r"), rows.map { it.project.id })
        assertEquals(ProjectActivity(ProjectActivityKind.Unread, 2), rows[0].activity)
        assertEquals(ProjectActivity(ProjectActivityKind.NoChats), rows[1].activity)
    }

    @Test fun `loaded activity follows the needs attention, running, unread precedence`() {
        val me = "9d2e2e42-7cb1-57e5-90c6-d2a98de60c49"
        fun row(status: ChatStatus, unread: Boolean = false, project: String = "p") = ChatSummary(
            "1", "t", status, Instant.now(), unread = unread, projectId = project, ownerId = me,
        )
        val rows = listOf(
            row(ChatStatus.Error),
            row(ChatStatus.Running, project = "r"),
            row(ChatStatus.Waiting, unread = true, project = "d"),
            row(ChatStatus.Waiting, project = "d"),
            row(ChatStatus.Waiting, project = "q"),
        )
        val marks = loadedActivity(rows, me)
        assertEquals(ProjectActivity(ProjectActivityKind.NeedsAttention), marks.getValue("p"))
        assertEquals(ProjectActivity(ProjectActivityKind.Thinking), marks.getValue("r"))
        assertEquals(ProjectActivity(ProjectActivityKind.Unread, 1), marks.getValue("d"))
        assertEquals(ProjectActivity(ProjectActivityKind.Read, 1), marks.getValue("q"))
    }

    @Test fun `activity falls back to no chats`() {
        assertEquals(ProjectActivity(ProjectActivityKind.NoChats), activityOf(ProjectSummary("p")))
    }

    @Test fun `pins append to the end, unpin and reorder like the server`() = runBlocking {
        val pinned = mutableMapOf("p" to 1)
        var summaries = summariesJSON(pinned)
        val calls = mutableListOf<String>()
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { summaries },
            pin = { organization, project ->
                calls.add("pin $organization $project")
                pinned[project] = (pinned.values.maxOrNull() ?: 0) + 1
                summaries = summariesJSON(pinned)
            },
            unpin = { organization, project ->
                calls.add("unpin $organization $project")
                pinned.remove(project)
                summaries = summariesJSON(pinned)
            },
            reorder = { ids ->
                calls.add("reorder $ids")
                val next = LinkedHashMap<String, Int>()
                ids.forEachIndexed { index, id -> next[id] = index + 1 }
                pinned.keys.filter { it !in next }.forEachIndexed { index, id -> next[id] = ids.size + index + 1 }
                pinned.clear()
                pinned.putAll(next)
                summaries = summariesJSON(pinned)
            },
        ))
        pins.load()
        assertEquals(listOf("p"), pins.summaries.orEmpty().pinnedIDs())
        assertTrue(pins.canPin)

        pins.pin(ChatProject("d", "Dashboard", "org", owner = "me"))
        assertEquals(listOf("p", "d"), pins.summaries.orEmpty().pinnedIDs())
        assertEquals(2, pins.summaries.orEmpty().first { it.projectId == "d" }.pinOrder)

        pins.movePinned("d", shown = listOf("p", "d"), by = -1)
        assertEquals(listOf("d", "p"), pins.summaries.orEmpty().pinnedIDs())

        pins.unpin(ChatProject("p", "Platform API", "org", owner = "me"))
        assertEquals(listOf("d"), pins.summaries.orEmpty().pinnedIDs())

        assertEquals(listOf("pin org d", "reorder [d, p]", "unpin org p"), calls)
    }

    @Test fun `a move swaps with the neighbour the tab shows, not a pin in the other tab`() = runBlocking {
        // The global pin order ranks a shared project between two own pins.
        var summaries = """[{"project_id":"p","pinned":true,"pin_order":1},
            {"project_id":"s","pinned":true,"pin_order":2},
            {"project_id":"d","pinned":true,"pin_order":3}]"""
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { summaries },
            pin = { _, _ -> error("not called") },
            unpin = { _, _ -> error("not called") },
            reorder = { ids -> summaries = ids.withIndex()
                .joinToString(",") { (index, id) -> """{"project_id":"$id","pinned":true,"pin_order":${index + 1}}""" }
                .let { "[$it]" } },
        ))
        pins.load()
        // The Yours tab shows p and d, with the shared s between them.
        pins.movePinned("p", shown = listOf("p", "d"), by = 1)
        assertEquals(listOf("d", "s", "p"), pins.summaries.orEmpty().pinnedIDs())
        // No neighbour beyond either end of the tab.
        pins.movePinned("d", shown = listOf("d", "p"), by = -1)
        pins.movePinned("p", shown = listOf("d", "p"), by = 1)
        assertEquals(listOf("d", "s", "p"), pins.summaries.orEmpty().pinnedIDs())
    }

    private fun summariesJSON(pinned: Map<String, Int>): String {
        val rows = JSONArray()
        for (id in listOf("p", "d")) {
            rows.put(JSONObject()
                .put("project_id", id)
                .put("pinned", pinned.containsKey(id))
                .put("pin_order", pinned[id] ?: 0))
        }
        return rows.toString()
    }

    @Test fun `an answer from before a pin does not undo it`() = runBlocking {
        val before = """[{"project_id":"p","pinned":false,"pin_order":0}]"""
        val after = """[{"project_id":"p","pinned":true,"pin_order":1}]"""
        val answers = List(3) { CompletableDeferred<String>() }
        val asked = AtomicInteger()
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { answers[asked.getAndIncrement()].await() },
            pin = { _, _ -> }, unpin = { _, _ -> }, reorder = { }))
        answers[0].complete(before)
        pins.load()
        val late = launch { pins.load() }
        while (asked.get() < 2) yield()
        answers[2].complete(after)
        pins.pin(ChatProject("p", "Platform API", "org"))
        answers[1].complete(before)
        late.join()
        assertEquals(listOf("p"), pins.summaries.orEmpty().pinnedIDs())
    }

    @Test fun `a moved chat offers to pin its new project`() = runBlocking {
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { """[{"project_id":"a"},{"project_id":"b"},{"project_id":"p","pinned":true,"pin_order":1}]""" },
            pin = { _, _ -> }, unpin = { _, _ -> }, reorder = { }))
        val chat = ChatSummary("c", "Chat", ChatStatus.Waiting, Instant.EPOCH)
        assertFalse(pins.offersPin(chat, "a"))
        pins.load()
        assertTrue(pins.offersPin(chat, "a"))
        assertTrue(pins.offersPin(chat.copy(projectId = "p"), "a"))
        assertFalse(pins.offersPin(chat.copy(projectId = "b"), "a"))
        assertFalse(pins.offersPin(chat.copy(pinOrder = 1), "a"))
        assertFalse(pins.offersPin(chat, "p"))
        assertFalse(pins.offersPin(chat, "unknown"))
    }

    @Test fun `a missing pin route hides pinning without failing`() = runBlocking {
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { """[{"project_id":"p","pinned":true,"pin_order":1}]""" },
            pin = { _, _ -> throw HttpFailure(404) },
            unpin = { _, _ -> throw HttpFailure(404) },
            reorder = { _ -> throw HttpFailure(404) },
        ))
        pins.load()
        assertTrue(pins.canPin)
        val project = ChatProject("p", "Platform API", "org", owner = "me")
        pins.pin(project)
        assertTrue(pins.routesMissing)
        assertFalse(pins.canPin)
        assertEquals(1, pins.summaries.orEmpty().first { it.projectId == "p" }.pinOrder)
        pins.unpin(project)
        pins.reorder(listOf("p"))
    }

    @Test fun `a failing pin request rolls the optimistic state back and rethrows`() = runBlocking {
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { """[{"project_id":"p","pinned":true,"pin_order":1}]""" },
            pin = { _, _ -> throw HttpFailure(500) },
            unpin = { _, _ -> throw HttpFailure(500) },
            reorder = { _ -> throw HttpFailure(500) },
        ))
        pins.load()
        assertThrows(HttpFailure::class.java) { runBlocking { pins.pin(ChatProject("d", "Dashboard", "org", owner = "me")) } }
        assertEquals(listOf("p"), pins.summaries.orEmpty().pinnedIDs())
        assertThrows(HttpFailure::class.java) { runBlocking { pins.reorder(listOf("p")) } }
        assertEquals(1, pins.summaries.orEmpty().first { it.projectId == "p" }.pinOrder)
    }

    @Test fun `leaving the page lets a pin change finish and later changes still settle`() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        var loads = 0
        var fail = false
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { loads++; """[{"project_id":"p","pinned":true,"pin_order":1}]""" },
            pin = { _, _ -> gate.await(); if (fail) throw HttpFailure(500) },
            unpin = { _, _ -> },
            reorder = { },
        ))
        pins.load()
        val page = launch { pins.pin(ChatProject("d", "Dashboard", "org")) }
        yield()
        page.cancel()
        gate.complete(Unit)
        page.join()
        assertEquals(2, loads)
        fail = true
        assertThrows(HttpFailure::class.java) { runBlocking { pins.pin(ChatProject("d", "Dashboard", "org")) } }
        assertEquals(3, loads)
        assertEquals(listOf("p"), pins.summaries.orEmpty().pinnedIDs())
    }

    @Test fun `chat changes reload the summaries together and only those that count`() = runBlocking {
        var loads = 0
        val pins = ProjectPins(ProjectPins.Service(
            summaries = { loads++; "[]" }, pin = { _, _ -> }, unpin = { _, _ -> }, reorder = { }))
        val job = launch { pins.run(interval = 50) }
        withTimeout(3000) {
            while (loads < 1) delay(5)
            repeat(5) { pins.invalidate(); yield() }
            while (loads < 2) delay(5)
            delay(120)
        }
        assertEquals(2, loads)
        job.cancelAndJoin()

        val chat = ChatSummary("c", "T", ChatStatus.Waiting, Instant.EPOCH, projectId = "p")
        fun counts(kind: String, chat: ChatSummary) = ChatWatch(kind, chat, null, null, null).changesProjectSummaries
        assertTrue(counts("status_change", chat))
        assertTrue(counts("project_change", chat.copy(projectId = null)))
        assertFalse(counts("status_change", chat.copy(projectId = null)))
        assertFalse(counts("status_change", chat.copy(parentId = "root")))
        assertFalse(counts("title_change", chat))
    }

    @Test fun `two unpins that fail together both come back, also without a reload`() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        var online = true
        var loads = 0
        val pins = ProjectPins(ProjectPins.Service(
            summaries = {
                loads++
                if (!online) throw java.io.IOException("down")
                """[{"project_id":"p","pinned":true,"pin_order":1},{"project_id":"d","pinned":true,"pin_order":2}]"""
            },
            pin = { _, _ -> },
            unpin = { _, _ -> gate.await(); throw HttpFailure(500) },
            reorder = { },
        ))
        pins.load()
        online = false
        val both = listOf("p", "d").map { id -> async { runCatching { pins.unpin(ChatProject(id, id, "org")) } } }
        yield()
        assertEquals(emptyList<String>(), pins.summaries.orEmpty().pinnedIDs())
        gate.complete(Unit)
        both.awaitAll()
        assertEquals(listOf("p", "d"), pins.summaries.orEmpty().pinnedIDs())
        assertEquals(2, loads)
    }
}
