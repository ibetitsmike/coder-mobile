package com.coder.agents.conversation

import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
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

    @Test fun `a saved copy keeps the questions and plans and does not ask for them again`() = runBlocking {
        val chat = JSONObject().put("id", chatId)
        for (row in cases()) {
            val name = row.getString("name")
            var state = seed(row)
            for (read in state.nestedReads()) {
                state = state.withNested(read, requests.readNestedCalls(read.messageId) { journal(row, read.messageId) })
            }
            val copy = JSONObject(state.encodeCopy(chat, Int.MAX_VALUE).toString())
            val restored = decodeCopy(chatId, copy)
            assertEquals(name, state.messages, restored.messages)
            assertEquals(name, state.openQuestions()?.id, restored.openQuestions()?.id)
            assertEquals(name, state.openPlan(), restored.openPlan())
            assertEquals(name, state.nested.values.any { it.isNotEmpty() }, copy.has("nested_calls"))
            val known = restored.nested.values.flatten().map { it.messageId }.toSet()
            assertTrue(name, restored.nestedReads().none { it.messageId in known })
        }
    }

    @Test fun `a journal entry counts with its message and goes with it`() = runBlocking {
        val row = case("async_question")
        var state = seed(row)
        val read = state.nestedReads().single()
        state = state.withNested(read, requests.readNestedCalls(read.messageId) { journal(row, read.messageId) })
        val chat = JSONObject().put("id", chatId)
        fun size(json: JSONObject) = json.toString().toByteArray().size
        val rows = state.messages.filter { it.id >= read.messageId }.sumOf { size(it.server!!.json) }
        val calls = state.nested.getValue(read.messageId).sumOf { size(it.server!!.json) }
        assertTrue(state.encodeCopy(chat, rows + calls)!!.has("nested_calls"))
        assertFalse(state.encodeCopy(chat, rows + calls - 1)!!.has("nested_calls"))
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

    private data class SearchCall(
        val messageId: Long,
        val bashId: String,
        val name: String = "ask_user_question",
        val question: String = "Question?",
        val async: Boolean = true,
        val error: Boolean = false,
        val direct: Boolean = false,
    )

    private fun searchId(messageId: Long) = "00000000-0000-4000-8000-%012d".format(messageId)

    private fun searchBash(call: SearchCall): List<ChatMessage> {
        val command = if (call.name == "propose_plan") "coder tool propose_plan" else "coder tool ask_user_question"
        val bash = MessageBlock.Tool(call.bashId, "bash",
            Payload(JSONObject().put("command", command).toString(), false), false)
        val result = ToolResult(Payload("{}", false), failed = false, streaming = false, reasoning = "")
        return listOf(
            ChatMessage(call.messageId, "assistant", MessageContent(listOf(bash))),
            ChatMessage(call.messageId + 1, "tool", MessageContent(results = mapOf(call.bashId to result))),
        )
    }

    private fun searchDirect(call: SearchCall): List<ChatMessage> {
        val id = searchId(call.messageId)
        val questions = JSONArray().put(JSONObject().put("question", call.question))
        val args = JSONObject().put("questions", questions)
        val result = JSONObject().put("questions", questions).put("async", call.async)
        val tool = MessageBlock.Tool(id, "ask_user_question", Payload(args.toString(), false), false)
        val toolResult = ToolResult(Payload(result.toString(), false), failed = false, streaming = false, reasoning = "")
        return listOf(ChatMessage(call.messageId, "assistant", MessageContent(
            listOf(tool), mapOf(id to toolResult))))
    }

    private fun searchJournal(call: SearchCall): String {
        val questions = JSONArray().put(JSONObject().put("question", call.question))
        val input = if (call.name == "ask_user_question") JSONObject().put("questions", questions) else JSONObject()
        val userResult = if (call.name == "ask_user_question")
            JSONObject().put("questions", questions).put("async", call.async) else JSONObject()
        val result = if (call.error) JSONObject().put("status", "error")
            .put("error", JSONObject().put("message", "failed")) else JSONObject().put("status", "completed")
        val row = JSONObject()
            .put("key", JSONObject()
                .put("chat_id", chatId)
                .put("assistant_message_id", call.messageId)
                .put("provider_call_id", call.bashId)
                .put("request_id", searchId(call.messageId)))
            .put("tool_id", "builtin:${call.name}")
            .put("state", "completed")
            .put("seq", 1)
            .put("input", input)
            .put("user_result", userResult)
            .put("result", result)
        return JSONObject().put("calls", JSONArray().put(row)).toString()
    }

    private fun searchState(calls: List<SearchCall>, answered: Long? = null): ConversationState {
        val messages = buildList {
            add(ChatMessage(1, "user", MessageContent()))
            for (call in calls) addAll(if (call.direct) searchDirect(call) else searchBash(call))
            if (answered != null) add(ChatMessage(100, "user", MessageContent(), answerTo = searchId(answered)))
        }
        return ConversationState(chatId, messages, emptyList(), false, 1)
    }

    private suspend fun search(
        state: ConversationState,
        journals: Map<Long, String>,
    ): Pair<ConversationState, List<Long>> {
        val requested = mutableListOf<Long>()
        val merged = state.withNestedCalls(requests) { url ->
            val messageId = requireNotNull(url.queryParameter("min_message_id")).toLong()
            requested += messageId
            journals[messageId] ?: JSONObject().put("calls", JSONArray()).toString()
        }
        return merged to requested
    }

    private suspend fun searchCalls(
        vararg calls: SearchCall,
        answered: Long? = null,
    ): Pair<ConversationState, List<Long>> =
        search(searchState(calls.toList(), answered), calls.filterNot { it.direct }
            .associate { it.messageId to searchJournal(it) })

    @Test fun `a question behind three later plans is found`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "bash-question", question = "Older question?"),
            SearchCall(4, "bash-plan-1", name = "propose_plan"),
            SearchCall(6, "bash-plan-2", name = "propose_plan"),
            SearchCall(8, "bash-plan-3", name = "propose_plan"),
        )
        assertEquals(listOf(8L, 6L, 4L, 2L), requested)
        assertEquals("Older question?", merged.openQuestions()?.questions?.single()?.question)
    }

    @Test fun `a question behind three later question errors is found`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "bash-question", question = "Older question?"),
            SearchCall(4, "bash-error-1", error = true),
            SearchCall(6, "bash-error-2", error = true),
            SearchCall(8, "bash-error-3", error = true),
        )
        assertEquals(listOf(8L, 6L, 4L, 2L), requested)
        assertEquals("Older question?", merged.openQuestions()?.questions?.single()?.question)
    }

    @Test fun `a newer open question stops after one read`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "bash-old", question = "Older question?"),
            SearchCall(4, "bash-new", question = "Newer question?"),
        )
        assertEquals(listOf(4L), requested)
        assertEquals("Newer question?", merged.openQuestions()?.questions?.single()?.question)
    }

    @Test fun `an answered question stops the search`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "bash-old", question = "Older question?"),
            SearchCall(4, "bash-new", question = "Newer question?"),
            answered = 4,
        )
        assertEquals(listOf(4L), requested)
        assertNull(merged.openQuestions())
        assertTrue(QuestionHistory(merged.shownMessages).answered(searchId(4)))
    }

    @Test fun `a direct async question does not hide a newer bash question`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "direct-a", question = "A?", direct = true),
            SearchCall(4, "bash-b", question = "B?"),
            SearchCall(6, "bash-plan", name = "propose_plan"),
        )
        assertEquals(listOf(6L, 4L), requested)
        assertEquals("B?", merged.openQuestions()?.questions?.single()?.question)
    }

    @Test fun `a newer direct async question prevents older reads`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "bash-old", question = "Older?"),
            SearchCall(4, "bash-new", question = "Newer bash?"),
            SearchCall(8, "direct-new", question = "Direct?", direct = true),
        )
        assertEquals(emptyList<Long>(), requested)
        assertEquals("Direct?", merged.openQuestions()?.questions?.single()?.question)
    }

    @Test fun `blocking bash questions in the last turn are gathered`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "bash-first", question = "First?", async = false),
            SearchCall(4, "bash-second", question = "Second?", async = false),
        )
        assertEquals(listOf(4L, 2L), requested)
        assertEquals(listOf("First?", "Second?"), merged.openQuestions()?.questions?.map { it.question })
    }

    @Test fun `an answered direct question does not hide a newer async bash question`() = runBlocking {
        val (merged, requested) = searchCalls(
            SearchCall(2, "direct-a", question = "Answered?", async = false, direct = true),
            SearchCall(4, "bash-b", question = "B?"),
            SearchCall(6, "bash-plan", name = "propose_plan"),
            answered = 2,
        )
        assertEquals(listOf(6L, 4L), requested)
        assertEquals("B?", merged.openQuestions()?.questions?.single()?.question)
    }

    @Test fun `older turns stop after five reads`() = runBlocking {
        val messages = buildList {
            for (turn in 0 until 7) {
                val userId = 1L + turn * 3
                add(ChatMessage(userId, "user", MessageContent()))
                addAll(searchBash(SearchCall(userId + 1, "bash-$turn")))
            }
            add(ChatMessage(22, "user", MessageContent()))
            addAll(searchBash(SearchCall(23, "bash-last-1")))
            addAll(searchBash(SearchCall(25, "bash-last-2")))
        }
        val state = ConversationState(chatId, messages, emptyList(), false, 1)
        val (merged, requested) = search(state, emptyMap())
        assertEquals(listOf(25L, 23L, 20L, 17L, 14L, 11L, 8L), requested)
        assertNull(merged.openQuestions())
    }

    @Test fun `a nested read failure is thrown`() {
        val state = searchState(listOf(SearchCall(2, "bash-question")))
        assertThrows(IOException::class.java) {
            runBlocking { state.withNestedCalls(requests) { throw IOException("offline") } }
        }
    }
}
