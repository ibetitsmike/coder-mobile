package com.coder.agents.assistant

import com.coder.agents.auth.SessionExpired
import com.coder.agents.testAccount
import java.io.IOException
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AgentsDigestTest {
    private val now = Instant.parse("2026-02-03T10:00:00Z")
    private val reads = ConcurrentHashMap<String, Int>()

    private fun chat(id: String, status: String, hoursAgo: Long = 1, unread: Boolean = false, extra: String = "") =
        """{"id":"$id","title":"Title $id","status":"$status","owner_id":"user","updated_at":"${now.minusSeconds(hoursAgo * 3600)}","has_unread":$unread$extra}"""

    private fun asked(tool: String, answered: Boolean = false): String {
        val answer = if (answered) """{"id":5,"role":"user","content":[{"type":"text","text":"Yes"}]},""" else ""
        return """{"messages":[$answer{"id":4,"role":"tool","content":[{"type":"tool-result","tool_call_id":"q","tool_name":"$tool","result":{}}]},
            {"id":3,"role":"assistant","content":[{"type":"tool-call","tool_name":"$tool","tool_call_id":"q","args":{"questions":[{"question":"Proceed?"}]}}]}]}"""
    }

    private fun digest(active: List<String> = emptyList(), idle: List<String> = emptyList(), messages: (String) -> String = { """{"messages":[]}""" }) =
        runBlocking {
            loadAgentsDigest(testAccount(), now) { url: HttpUrl ->
                val id = url.pathSegments.getOrNull(3)
                when {
                    id != null -> messages(id.also { reads.merge(it, 1, Int::plus) })
                    "status:waiting" in url.queryParameter("q").orEmpty() -> idle.toString()
                    else -> active.toString()
                }
            }
        }

    @Test fun `a chat with an open question or plan needs the user although the server calls it idle`() {
        val digest = digest(
            active = listOf(chat("parked", "requires_action"), chat("run", "running"), chat("stop", "interrupting"), chat("broke", "error")),
            idle = listOf(chat("ask", "waiting"), chat("plan", "waiting"), chat("answered", "waiting"), chat("old", "waiting", hoursAgo = 90)),
        ) { id ->
            when (id) {
                "ask", "old" -> asked("ask_user_question")
                "plan" -> asked("propose_plan")
                "answered" -> asked("ask_user_question", answered = true)
                else -> error("$id is not idle")
            }
        }
        assertEquals(listOf("parked", "ask", "plan", "old"), digest.needsYou.map { it.id })
        assertEquals(listOf("broke"), digest.failed.map { it.id })
        assertEquals(listOf("run", "stop"), digest.working.map { it.id })
        assertEquals(0, digest.unchecked)
    }

    @Test fun `answer waits are counted once without reading their messages`() {
        val waiting = chat("parked", "waiting", extra = ""","fork_activity":{"waits_for_answer":true}""")
        val digest = digest(
            active = listOf(chat("active", "requires_action")),
            idle = listOf(waiting, chat("ask", "waiting")),
        ) { id ->
            if (id == "ask") asked("ask_user_question") else error("$id is not idle")
        }
        assertEquals(listOf("active", "parked", "ask"), digest.needsYou.map { it.id })
        assertEquals(1, reads["ask"])
        assertEquals(null, reads["parked"])
    }

    @Test fun `an answer wait still counts when the attention waiting read fails`() {
        val waiting = chat("parked", "waiting", extra = ""","fork_activity":{"waits_for_answer":true}""")
        var waitingReads = 0
        val digest = runBlocking {
            loadAgentsDigest(testAccount(), now) { url: HttpUrl ->
                val id = url.pathSegments.getOrNull(3)
                when {
                    id != null -> {
                        reads.merge(id, 1, Int::plus)
                        """{"messages":[]}"""
                    }
                    "status:waiting" in url.queryParameter("q").orEmpty() -> {
                        waitingReads++
                        if (waitingReads == 1) throw IOException() else listOf(waiting).toString()
                    }
                    else -> "[]"
                }
            }
        }
        assertEquals(listOf("parked"), digest.needsYou.map { it.id })
        assertTrue(reads.isEmpty())
    }

    @Test fun `old failures, archived chats, subagents and other people's chats do not count`() {
        val digest = digest(active = listOf(chat("old", "error", hoursAgo = 30), chat("unread", "error", hoursAgo = 30, unread = true),
            chat("archived", "error", extra = ""","archived":true"""), chat("child", "running", extra = ""","parent_chat_id":"x""""),
            chat("other", "running").replace("\"user\"", "\"someone\"")))
        assertEquals(listOf("unread"), digest.failed.map { it.id })
        assertTrue(digest.working.isEmpty())
    }

    @Test fun `a check is tried twice, at most twelve chats are read, and recent ones left out are counted`() {
        val idle = (1..14).map { chat("c$it", "waiting") }
        val digest = digest(idle = idle) { id -> if (id == "c2") throw IOException() else """{"messages":[]}""" }
        assertEquals(3, digest.unchecked)
        assertEquals(12, reads.size)
        assertEquals(2, reads["c2"])
        assertEquals(1, reads["c3"])
    }

    @Test fun `an ended session is not a failed check`() {
        assertThrows(SessionExpired::class.java) { digest(idle = listOf(chat("c", "waiting"))) { throw SessionExpired() } }
    }

    @Test fun `an assistant gets a title as one short line`() {
        assertEquals("Fix the build", assistantTitle("  Fix\n\nthe\u200b\tbuild "))
        val rocket = "\uD83D\uDE80"
        assertEquals(rocket.repeat(100), assistantTitle(rocket.repeat(100)))
        assertEquals(rocket.repeat(99) + "…", assistantTitle(rocket.repeat(101)))
    }

    @Test fun `a locked phone or app gives counts without titles`() {
        val digest = digest(active = listOf(chat("a", "requires_action"), chat("b", "error"), chat("c", "running")))
        val open = digest.report(hideTitles = false)
        assertEquals(listOf("Title a" to "needs_you", "Title b" to "failed", "Title c" to "working"), open.chats.map { it.title to it.state })
        val locked = digest.report(hideTitles = true)
        assertTrue(locked.chats.isEmpty())
        assertTrue(locked.titlesHidden)
        assertEquals(listOf(1, 1, 1), listOf(locked.needsYou, locked.failed, locked.working))
    }
}
