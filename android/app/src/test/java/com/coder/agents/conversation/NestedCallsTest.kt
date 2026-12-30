package com.coder.agents.conversation

import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NestedCallsTest {
    private val origin = "https://coder.example.com".toHttpUrl()

    private fun fixture(name: String): String = requireNotNull(
        javaClass.getResourceAsStream("/chat-nested-calls/$name")
    ).bufferedReader().use { it.readText() }

    private val contract = JSONObject(fixture("cases.json"))
    private val chatId = contract.getString("chat_id")
    private val answer = contract.getString("answer")
    private val requests = ConversationRequests(origin, chatId)

    private fun cases(): List<JSONObject> {
        val rows = contract.getJSONArray("cases")
        return List(rows.length()) { rows.getJSONObject(it) }
    }

    private fun case(name: String) = cases().single { it.getString("name") == name }

    private fun seed(row: JSONObject): ConversationState = ConversationState.seed(chatId,
        JSONObject().put("messages", row.getJSONArray("messages")))

    private fun journal(row: JSONObject, messageId: Long): String {
        val selected = JSONArray()
        val calls = row.getJSONArray("nested_calls")
        for (index in 0 until calls.length()) {
            val call = calls.getJSONObject(index)
            val owner = call.getJSONObject("key").getLong("assistant_message_id")
            if (row.getString("name") == "wrong_message" || owner == messageId) selected.put(call)
        }
        return JSONObject().put("calls", selected).toString()
    }

    @Test fun `all nested call cases preserve the ordinary question and plan behavior`() = runBlocking {
        for (row in cases()) {
            val name = row.getString("name")
            var state = seed(row)
            val reads = state.nestedReads()
            val expectedReads = row.getJSONArray("reads")
            val wanted = (0 until expectedReads.length()).map { expectedReads.getLong(it) }.toSet()
            assertEquals(name, wanted, reads.map { it.messageId }.toSet())
            for (read in reads) {
                val calls = requests.readNestedCalls(read.messageId) { journal(row, read.messageId) }
                state = state.withNested(read, calls)
            }

            val expected = row.getJSONObject("expected")
            val expectedQuestion = expected.optJSONObject("open_question")
            val question = state.openQuestions()
            if (expectedQuestion == null) {
                assertNull(name, question)
            } else {
                assertNotNull(name, question)
                assertEquals(name, expectedQuestion.getString("id"), question!!.id)
                assertEquals(name, expectedQuestion.getBoolean("async"), question.async)
                assertEquals(name, expectedQuestion.getBoolean("secret"), question.secret)
                val texts = expectedQuestion.getJSONArray("questions")
                assertEquals(name, (0 until texts.length()).map { texts.getString(it) },
                    question.questions.map { it.question })
                if (!question.secret) assertEquals(name, expectedQuestion.getString("reply"), question.reply(answer).text)
            }

            val expectedPlan = expected.opt("open_plan") as? String
            assertEquals(name, expectedPlan != null, state.openPlan())
            if (expectedPlan != null) assertNotNull(name, state.completedTool(expectedPlan, "propose_plan"))
            val history = QuestionHistory(state.shownMessages)
            val answered = expected.getJSONArray("answered")
            for (index in 0 until answered.length()) {
                assertTrue("$name:${answered.getString(index)}", history.answered(answered.getString(index)))
            }
        }
    }

    @Test fun `nested pages use the cursor and keep only the highest completed copy`() = runBlocking {
        val first = fixture("page-1.json")
        val second = fixture("page-2.json")
        val seen = mutableListOf<okhttp3.HttpUrl>()
        val calls = requests.readNestedCalls(2) { url ->
            seen += url
            if (seen.size == 1) first else second
        }
        assertEquals(2, seen.size)
        assertEquals("2", seen[0].queryParameter("min_message_id"))
        assertEquals("3", seen[0].queryParameter("before_message_id"))
        assertEquals("200", seen[0].queryParameter("limit"))
        assertEquals(JSONObject(first).getString("next_page"), seen[1].queryParameter("page"))
        assertEquals("200", seen[1].queryParameter("limit"))
        assertNull(seen[1].queryParameter("min_message_id"))
        assertNull(seen[1].queryParameter("before_message_id"))
        assertEquals(listOf("00000000-0000-4000-8000-000000000001"), calls.map { it.id })
    }

    @Test fun `an endless cursor stops after five requests`() = runBlocking {
        var requestsMade = 0
        val calls = requests.readNestedCalls(2) {
            requestsMade++
            JSONObject().put("calls", JSONArray()).put("next_page", "again").toString()
        }
        assertEquals(5, requestsMade)
        assertTrue(calls.isEmpty())
    }

    @Test fun `broken journal entries are skipped without throwing`() {
        val valid = case("async_question").getJSONArray("nested_calls").getJSONObject(0)
        val rows = JSONArray()
            .put("not an object")
            .put(JSONObject())
            .put(JSONObject().put("key", "wrong"))
            .put(JSONObject(valid.toString()).put("tool_id", "mcp:other"))
            .put(JSONObject(valid.toString()).put("key", JSONObject(valid.getJSONObject("key").toString())
                .put("chat_id", "another-chat")))
            .put(JSONObject(valid.toString()).put("key", JSONObject(valid.getJSONObject("key").toString())
                .put("request_id", "../../users/me")))
            .put(valid)
        val page = decodeNestedCalls(chatId, JSONObject().put("calls", rows).toString())
        assertEquals(1, page.calls.size)
        assertEquals(valid.getJSONObject("key").getString("request_id"), page.calls.single().id)
    }

    private fun bashState(vararg ended: String): ConversationState {
        val blocks = listOf("first", "second").map { id ->
            MessageBlock.Tool(id, "bash",
                Payload("""{"command":"coder tool ask_user_question"}""", false), false)
        }
        val results = ended.associateWith { bashResult() }
        val assistant = ChatMessage(2, "assistant", MessageContent(blocks))
        val result = ChatMessage(3, "tool", MessageContent(results = results))
        return ConversationState("chat", listOf(assistant, result), emptyList(), false, 1)
    }

    private fun bashResult() = ToolResult(Payload("{}", false), failed = false, streaming = false, reasoning = "")

    private fun withBashResults(state: ConversationState, vararg ended: String): ConversationState {
        val results = ended.associateWith { bashResult() }
        return state.copy(messages = state.messages.map { message ->
            if (message.id == 3L) message.copy(content = message.content.copy(
                results = message.content.results + results)) else message
        })
    }

    private fun nestedCall(id: String, bashId: String, seq: Long = 1) = NestedCall(
        id, 2, bashId, seq, "ask_user_question", true,
        Payload("{}", false), Payload("{}", false), false)

    @Test fun `call user result takes precedence over result content`() {
        val original = case("async_question").getJSONArray("nested_calls").getJSONObject(0)
        val user = JSONObject().put("questions", JSONArray().put(
            JSONObject().put("question", "From the call")))
        val call = JSONObject(original.toString()).put("user_result", user)
        val page = decodeNestedCalls(chatId, JSONObject().put("calls", JSONArray().put(call)).toString())
        val result = requireNotNull(page.calls.single().result)
        assertEquals("From the call", JSONObject(result.raw).getJSONArray("questions")
            .getJSONObject(0).getString("question"))
    }

    @Test fun `a second ended bash call starts a read with both ids`() {
        var state = bashState("first")
        val firstRead = NestedRead(2, setOf("first"))
        assertEquals(listOf(firstRead), state.nestedReads())
        state = state.withNested(firstRead, listOf(nestedCall("nested-1", "first")))
        assertTrue(state.nestedReads().isEmpty())

        state = withBashResults(state, "first", "second")
        val secondRead = NestedRead(2, setOf("first", "second"))
        assertEquals(listOf(secondRead), state.nestedReads())
        state = state.withNested(secondRead, listOf(
            nestedCall("nested-1", "first"), nestedCall("nested-2", "second")))
        assertTrue(state.nestedReads().isEmpty())
    }

    @Test fun `a read does not cover a bash call that ends while it runs`() {
        var state = bashState("first")
        val read = state.nestedReads().single()
        state = withBashResults(state, "first", "second")
        state = state.withNested(read, listOf(nestedCall("nested-1", "first")))
        assertEquals(listOf(NestedRead(2, setOf("first", "second"))), state.nestedReads())
    }

    @Test fun `an open read in the last turn is pending`() {
        val state = bashState("first")
        val withTurn = state.copy(messages = listOf(ChatMessage(1, "user", MessageContent())) + state.messages)
        assertTrue(withTurn.hasOpenNestedReadForLastTurn())
    }

    @Test fun `an open read is pending when the start of the turn is not loaded`() {
        assertTrue(bashState("first").hasOpenNestedReadForLastTurn())
    }

    @Test fun `an open read in an older turn is not pending`() {
        val state = bashState("first")
        val withTurns = state.copy(messages = listOf(ChatMessage(1, "user", MessageContent())) + state.messages +
            listOf(ChatMessage(4, "user", MessageContent()), ChatMessage(5, "assistant", MessageContent())))
        assertFalse(withTurns.hasOpenNestedReadForLastTurn())
    }

    @Test fun `overlapping reads merge calls by id and highest sequence`() {
        val state = bashState("first", "second")
        val firstRead = NestedRead(2, setOf("first"))
        val secondRead = NestedRead(2, setOf("first", "second"))
        val old = nestedCall("shared", "first", 1)
        val new = nestedCall("shared", "first", 2)
        val firstOnly = nestedCall("first-only", "first")
        val secondOnly = nestedCall("second-only", "second")
        val forward = state.withNested(firstRead, listOf(old, firstOnly))
            .withNested(secondRead, listOf(new, secondOnly))
        val reverse = state.withNested(secondRead, listOf(new, secondOnly))
            .withNested(firstRead, listOf(old, firstOnly))
        val expected = mapOf("shared" to new, "first-only" to firstOnly, "second-only" to secondOnly)
        assertEquals(expected, forward.nested[2]!!.associateBy { it.id })
        assertEquals(expected, reverse.nested[2]!!.associateBy { it.id })
        assertTrue(forward.nestedReads().isEmpty())
        assertTrue(reverse.nestedReads().isEmpty())
    }

}
