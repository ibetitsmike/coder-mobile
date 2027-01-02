package com.coder.agents.chats

import java.time.Instant
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatSummaryTest {
    private fun fixture(name: String) = requireNotNull(javaClass.getResourceAsStream("/$name/captured-local.json"))
        .bufferedReader().use { it.readText() }

    private fun decode(json: String): List<ChatSummary> =
        decodeChatPage(JSONObject(json).getJSONArray("body").toString()).rows

    private fun decodeRows(vararg rows: String) = decodeChatPage("""[${rows.joinToString(",")}]""").rows

    @Test fun `decodes the default sidebar capture into top-level chats`() {
        val chats = decode(fixture("chats-sidebar-default"))
        assertEquals(21, chats.size)
        val running = chats.first { it.id == "100000a8-0000-4000-8000-000000000168" }
        assertEquals("[redacted 15 chars]", running.title)
        assertEquals(ChatStatus.Running, running.status)
        assertEquals(Instant.parse("2026-02-01T19:51:00.001191Z"), running.updatedAt)
        assertFalse(running.unread)
        assertEquals(0, running.pinOrder)
        assertEquals("10000029-0000-4000-8000-000000000041", running.projectId)
        assertNull(running.summary)
        assertFalse(running.openPr)
        assertEquals(0, running.additions)
        assertEquals(0, running.deletions)

        val withPrs = chats.first { it.id.startsWith("100000c1") }
        assertEquals(Instant.parse("2026-02-01T00:45:00.000045Z"), withPrs.updatedAt)
        assertTrue(withPrs.openPr)
        assertEquals(0, withPrs.additions)
        assertEquals(0, withPrs.deletions)

        assertEquals(3, chats.count { it.unread })
    }

    @Test fun `keeps unknown statuses and optional defaults`() {
        val chats = decodeRows(
            """{"id":"c1","title":"T","status":"brand_new_status",
                "updated_at":"2026-02-01T05:05:00.000305Z","pin_order":2,"parent_chat_id":null}""",
            """{"id":"c2","title":"Archived","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z","archived":true}""",
            """{"id":"c3","title":"Child","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z","parent_chat_id":"p1"}""",
        )
        assertEquals(listOf("c1"), chats.map { it.id })
        assertEquals(ChatStatus.Unknown("brand_new_status"), chats[0].status)
        assertEquals(2, chats[0].pinOrder)
        assertNull(chats[0].projectId)
        assertNull(chats[0].summary)
        assertFalse(chats[0].unread)
    }

    @Test fun `decodes the automation that created the chat`() {
        val chats = decodeRows(
            """{"id":"c1","title":"T","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z","automation_id":"a1"}""",
            """{"id":"c2","title":"T","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z","automation_id":""}""",
            """{"id":"c3","title":"T","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z"}""",
        )
        assertEquals("a1", chats[0].automationId)
        assertNull(chats[1].automationId)
        assertNull(chats[2].automationId)
    }

    @Test fun `pull request badges follow the sole PR rule`() {
        val chats = decodeRows(
            """{"id":"p1","title":"One","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z",
                "diff_statuses":[{"pull_request_state":"open","url":"u",
                    "additions":74,"deletions":3}]}""",
            """{"id":"p2","title":"Merged without url","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z",
                "diff_statuses":[{"pull_request_state":"merged","additions":9,"deletions":1}]}""",
            """{"id":"p3","title":"Branch only","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z",
                "diff_statuses":[{"pull_request_state":"","additions":5,"deletions":5}]}""",
            """{"id":"p4","title":"Primary only","status":"waiting",
                "updated_at":"2026-02-01T05:05:00.000305Z",
                "diff_status":{"pull_request_state":"open","url":"u",
                    "additions":10,"deletions":2}}""",
        )
        val one = chats.first { it.id == "p1" }
        assertTrue(one.openPr)
        assertFalse(one.mergedPr)
        assertEquals(74, one.additions)
        assertEquals(3, one.deletions)
        val merged = chats.first { it.id == "p2" }
        assertFalse(merged.openPr)
        assertTrue(merged.mergedPr)
        assertEquals(0, merged.additions)
        assertEquals(0, merged.deletions)
        val branchOnly = chats.first { it.id == "p3" }
        assertFalse(branchOnly.openPr)
        val primaryOnly = chats.first { it.id == "p4" }
        assertFalse(primaryOnly.openPr)
        assertEquals(0, primaryOnly.additions)
    }

    @Test fun `error text outranks the previous turn and a closed PR is not open`() {
        val row = decodeRows("""{"id":"failed","title":"Chat","status":"error",
            "updated_at":"2026-11-13T22:27:24Z","last_error":{"message":"Build failed"},
            "last_turn_summary":"Earlier","diff_statuses":[{"pull_request_state":"closed","url":"u"}]}""").single()
        assertEquals("Build failed", row.summary)
        assertFalse(row.openPr)
    }

    @Test fun `paging counts wire rows while nesting flat children and excluding archived rows`() {
        val child = JSONObject().put("id", "c").put("parent_chat_id", "r").put("title", "Child")
            .put("status", "running").put("updated_at", "2026-11-13T22:27:24Z")
        val root = JSONObject(child.toString()).put("id", "r").put("parent_chat_id", JSONObject.NULL)
            .put("children", org.json.JSONArray().put(child))
        val archived = JSONObject(child.toString()).put("id", "a").put("archived", true)
        val body = "[$root,$child,$archived]"
        val page = decodeChatPage(body)
        assertEquals(3, page.rawCount)
        assertEquals("c", page.rows.single().children.single().id)
        assertEquals(listOf("r", "c", "a"), decodeChatPage(body, search = true).rows.map { it.id })
    }

    @Test fun `the archived view keeps archived roots the active view skips`() {
        val child = JSONObject().put("id", "c").put("parent_chat_id", "r").put("title", "Child")
            .put("status", "running").put("updated_at", "2026-11-13T22:27:24Z")
        val root = JSONObject(child.toString()).put("id", "r").put("parent_chat_id", JSONObject.NULL)
        val archived = JSONObject(root.toString()).put("id", "a").put("archived", true)
        val body = "[$root,$archived]"
        assertEquals(listOf("r"), decodeChatPage(body).rows.map { it.id })
        assertEquals(listOf("a"), decodeChatPage(body, archived = true).rows.map { it.id })
    }

    @Test fun `fork activity counts only the JSON true value`() {
        val values = listOf("true", "false", "\"true\"", "1", "null")
        val rows = values.mapIndexed { index, value ->
            """{"id":"c$index","title":"T","status":"waiting","updated_at":"2026-02-01T05:05:00Z",
                "fork_activity":{"waits_for_answer":$value}}"""
        }
        val decoded = decodeRows(*rows.toTypedArray())
        assertEquals(listOf(true, false, false, false, false), decoded.map { it.waitsForAnswer })
        assertFalse(decodeRows("""{"id":"old","title":"T","status":"waiting","updated_at":"2026-02-01T05:05:00Z"}""")
            .single().waitsForAnswer)
    }

    @Test fun `shown status marks only an unarchived waiting chat as needing an answer`() {
        fun row(status: String, archived: Boolean = false) = JSONObject(
            """{"id":"c","title":"T","status":"$status","updated_at":"2026-02-01T05:05:00Z",
                "archived":$archived,"fork_activity":{"waits_for_answer":true}}"""
        ).toChatSummary()
        val waiting = row("waiting")
        assertTrue(waiting.waitsForAnswer)
        assertEquals(ChatStatus.RequiresAction, waiting.shownStatus)
        assertEquals(ChatStatus.Waiting, waiting.status)
        assertEquals(ChatStatus.Running, row("running").shownStatus)
        assertEquals(ChatStatus.Waiting, row("waiting", archived = true).shownStatus)
    }

    @Test fun `question indicator requires a working status and an open answer`() {
        val statuses = listOf(ChatStatus.RequiresAction, ChatStatus.Error, ChatStatus.Running,
            ChatStatus.Interrupting, ChatStatus.Waiting, ChatStatus.Paused, ChatStatus.Unknown("future"))
        for (status in statuses) for (waitsForAnswer in listOf(false, true)) {
            val row = ChatSummary(id = "c", title = "T", status = status, updatedAt = Instant.EPOCH,
                waitsForAnswer = waitsForAnswer)
            assertEquals(status.working && waitsForAnswer, row.hasOpenQuestion)
        }
    }

    @Test fun `rejects the capture envelope`() {
        assertThrows(JSONException::class.java) { decodeChatPage(fixture("chats-sidebar-default")) }
    }
}
