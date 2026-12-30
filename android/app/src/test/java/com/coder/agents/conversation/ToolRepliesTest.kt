package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatStatus
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ToolRepliesTest {
    private val requests = ConversationRequests("https://coder.example.com".toHttpUrl(), "c")
    private val settings = ChatSettings.decode(JSONObject("""{"owner_id":"user","plan_mode":"plan","mcp_server_ids":["a"]}"""))
    private val model = ChatModel("m", "model", "p", "provider", emptyList(), null)
    private val record = ChatRecord("title", ChatStatus.Waiting, false, null, null, settings, owned = true)
    private val editor = Composer(ComposerDraft("existing"), ModelCatalog(listOf(model), null, false), connected = true)
    private fun call(id: String, name: String = "ask_user_question"): ChatMessage {
        val payload = if (name == "ask_user_question")
            Payload("""{"questions":[{"question":"Question $id","options":[{"label":"Yes"}]}]}""", false) else null
        return ChatMessage(id.toLong(), "assistant", MessageContent(
            listOf(MessageBlock.Tool(id, name, payload, false)), mapOf(id to ToolResult(payload, false, false, ""))))
    }
    private fun questionArray(vararg questions: JSONObject): JSONArray {
        val array = JSONArray()
        questions.forEach { array.put(it) }
        return array
    }

    private fun ask(
        id: Long,
        async: Boolean = false,
        argsQuestions: JSONArray? = null,
        resultQuestions: JSONArray? = null,
    ): ChatMessage {
        val fallback = questionArray(JSONObject().put("question", "Question $id")
            .put("options", questionArray(JSONObject().put("label", "Yes"))))
        val args = JSONObject().put("questions", argsQuestions ?: fallback)
        val result = JSONObject().put("questions", resultQuestions ?: fallback).put("async", async)
        return ChatMessage(id, "assistant", MessageContent(
            listOf(MessageBlock.Tool(id.toString(), "ask_user_question", Payload(args.toString(), false), false)),
            mapOf(id.toString() to ToolResult(Payload(result.toString(), false), false, false, ""))))
    }

    private fun boundary(id: Long, name: String): ChatMessage {
        val toolId = id.toString()
        return ChatMessage(id, "assistant", MessageContent(
            listOf(MessageBlock.Tool(toolId, name, null, false)),
            mapOf(toolId to ToolResult(Payload("{}", false), false, false, ""))))
    }

    private val user = ChatMessage(3, "user", TurnInput("custom").content().content())
    private val messages = listOf(call("1"), call("2"), user, call("4"), call("5", "propose_plan"))
    private val history = ConversationState("c", messages, emptyList(), false, 8)
    private val view = ConversationView(history, record, composer = editor)

    @Test fun `questions prefer arguments then direct or embedded result and filter duplicate other options`() {
        val data = JSONObject("""{"questions":[null,{"header":" Header ","question":" Pick ","options":[
            {"label":"One","description":"desc"},{"label":" OTHER "},42]}]}""")
        val expected = listOf(ToolQuestion("Header", "Pick", listOf(AnswerOption("One", "desc"))))
        assertEquals(expected, toolQuestions(data, JSONObject()))
        assertEquals(expected, toolQuestions(null, data))
        for (key in listOf("output", "content", "text")) {
            assertEquals(expected, toolQuestions(JSONObject("""{"questions":[]}"""), JSONObject().put(key, data.toString())))
        }
        assertTrue(toolQuestions(null, JSONObject().put("output", "not JSON")).isEmpty())
    }

    @Test fun `async comes only from the result object containing questions`() {
        val questions = questionArray(JSONObject().put("question", "Question"))
        assertFalse(toolQuestionAsync(JSONObject().put("questions", questions)))
        assertFalse(toolQuestionAsync(JSONObject().put("async", true)))
        assertFalse(toolQuestionAsync(JSONObject().put("questions", questions).put("async", "true")))
        assertTrue(toolQuestionAsync(JSONObject().put("questions", questions).put("async", true)))
        assertTrue(toolQuestionAsync(JSONObject().put("output",
            JSONObject().put("questions", questions).put("async", true))))

        val args = JSONObject().put("questions", questions).put("async", true)
        val result = JSONObject().put("questions", questions)
        val message = ChatMessage(4, "assistant", MessageContent(
            listOf(MessageBlock.Tool("4", "ask_user_question", Payload(args.toString(), false), false)),
            mapOf("4" to ToolResult(Payload(result.toString(), false), false, false, ""))))
        assertFalse(history.copy(messages = listOf(message)).openQuestions()!!.async)
    }

    @Test fun `single and multiple answer formats match the ordinary user text sent by the web`() {
        assertEquals("Other: sample", formatAnswers(listOf("Q"), listOf("Other: sample")))
        assertEquals("1. Topic: First\n2. Question 2: Other: typed", formatAnswers(listOf("Topic", "Question 2"),
            listOf("First", "Other: typed")))
        assertFalse(QuestionAnswer(null, " ").valid)
        assertTrue(QuestionAnswer(0).valid)
        assertThrows(IllegalArgumentException::class.java) { formatAnswers(listOf("Topic"), listOf("")) }
    }

    @Test fun `calls since the last user message can submit and any user message answers them`() {
        val timeline = QuestionHistory(messages)
        assertTrue(timeline.answered("2"))
        assertTrue(timeline.answered("1"))
        assertEquals("4", timeline.latest)
        assertFalse(view.accepts(ToolReply("1", "reply")))
        val reply = ToolReply("4", "reply")
        assertTrue(view.accepts(reply))
        assertFalse(view.copy(record = record.copy(owned = false)).accepts(reply))
        assertFalse(view.copy(history = history.copy(live = user.content)).accepts(reply))
        assertFalse(view.copy(history = history.copy(messages = messages + user.copy(id = 6))).accepts(reply))
        assertNull(QuestionHistory(messages + user.copy(id = 6)).latest)
    }

    @Test fun `open questions of several calls are gathered once each under the newest finished call`() {
        fun ask(id: Long, vararg questions: String, failed: Boolean = false, streaming: Boolean = false): ChatMessage {
            val args = JSONObject().put("questions", questions.map { JSONObject().put("question", it) })
            return ChatMessage(id, "assistant", MessageContent(
                listOf(MessageBlock.Tool("$id", "ask_user_question", Payload(args.toString(), false), false)),
                mapOf("$id" to ToolResult(Payload("{}", false), failed, streaming, ""))))
        }
        fun open(vararg messages: ChatMessage) = history.copy(messages = messages.toList()).openQuestions()
        val asked = open(ask(1, "Old"), user, ask(4, "A", "B"), ask(5, "B", "C"), ask(6, "D", failed = true), ask(7, "E", streaming = true))!!
        assertEquals("5", asked.id)
        assertEquals(listOf("A", "B", "C"), asked.questions.map { it.question })
        assertNull(open(ask(1, "Old"), user))
        assertNull(open(ask(4)))
    }

    @Test fun `unfinished questions stay pending without replacing finished questions`() {
        val finished = ask(1)
        val unfinishedCall = call("2")
        val unfinished = unfinishedCall.copy(content = unfinishedCall.content.copy(results = emptyMap()))
        val timeline = QuestionHistory(listOf(finished, unfinished))
        assertEquals(listOf("1", "2"), timeline.pending)
        assertEquals("1", history.copy(messages = listOf(finished, unfinished)).openQuestions()?.id)
    }

    @Test fun `implement clears planning on success only and neither tool consumes the draft`() {
        for (reply in listOf(ToolReply("4", "reply"), ToolReply("5", "Implement the plan.", true))) {
            assertTrue(view.accepts(reply))
            val submit = SubmissionRequest(reply, view, false)
            val buffer = Buffer()
            val request = submit.request(requests)
            assertEquals("/api/v2/chats/c/messages", request.url.encodedPath)
            request.body!!.writeTo(buffer)
            val body = JSONObject(buffer.readUtf8())
            assertEquals(reply.text, body.getJSONArray("content").getJSONObject(0).getString("text"))
            assertEquals("m", body.getString("model_config_id"))
            assertEquals("a", body.getJSONArray("mcp_server_ids").getString(0))
            assertFalse(body.has("busy_behavior"))
            assertEquals(reply.implement, body.has("plan_mode"))
            if (reply.implement) assertEquals("", body.getString("plan_mode"))
            val pending = submit.begin()
            val failed = submit.finish(pending, HttpFailure(403))
            assertEquals(editor.draft, failed.composer.draft)
            assertEquals(messages, failed.history!!.shownMessages)
            assertTrue(failed.record!!.settings!!.planning)
            val success = submit.finish(pending)
            assertEquals(!reply.implement, success.record!!.settings!!.planning)
            assertEquals(editor.draft, success.composer.draft)
        }
        assertEquals("/api/v2/chats/files/f", requests.file("f").encodedPath)
        assertThrows(IllegalArgumentException::class.java) { requests.file("../f") }
    }

    @Test fun `answer lines are removed from a copied user part only`() {
        val original = JSONArray()
            .put(JSONObject().put("type", "text").put("text", "Answer to ask_user_question call q-1:\nYes"))
            .put(JSONObject().put("type", "text").put("text", "tail").put("origin", "user"))
        val answer = answerParts(original)!!
        assertEquals("q-1", answer.first)
        assertEquals("Yes", answer.second.getJSONObject(0).getString("text"))
        assertEquals("tail", answer.second.getJSONObject(1).getString("text"))
        assertEquals("Answer to ask_user_question call q-1:\nYes",
            original.getJSONObject(0).getString("text"))

        val empty = answerParts(JSONArray().put(JSONObject().put("type", "text")
            .put("text", "Answer to ask_user_question call q-1:")))!!
        assertEquals("", empty.second.getJSONObject(0).getString("text"))
        assertNull(answerParts(JSONArray().put(JSONObject().put("type", "text")
            .put("text", "Answer to ask_user_question call q-1:\nYes").put("origin", "agent"))))
        assertNull(answerParts(JSONArray()
            .put(JSONObject().put("type", "text").put("text", "Answer to ask_user_question call q-1:\nYes"))
            .put(JSONObject().put("type", "text").put("origin", "agent"))))
        assertNull(answerParts(JSONArray().put(JSONObject().put("type", "reasoning")
            .put("text", "Answer to ask_user_question call q-1:\nYes"))))
    }

    @Test fun `answer lines keep a colon in the call id when sent and read`() {
        val id = "functions.ask_user_question:0"
        val reply = PendingQuestion(id, listOf(ToolQuestion("", "Question", emptyList())), async = true).reply("Yes")
        assertEquals("Answer to ask_user_question call $id:\nYes", reply.text)
        assertEquals(id, parseAnswerLine(reply.text)?.id)

        val parts = JSONArray().put(JSONObject().put("type", "text").put("text", reply.text))
        val answer = answerParts(parts)!!
        assertEquals(id, answer.first)
        assertEquals("Yes", answer.second.getJSONObject(0).getString("text"))
        val prompts = JSONObject().put("prompts", JSONArray().put(JSONObject().put("text", reply.text))).toString()
        assertTrue(parsePrompts(prompts).isEmpty())
    }

    @Test fun `plain messages answer blocking questions but leave async questions open`() {
        val async = ask(1, async = true)
        val blocking = ask(2)
        assertEquals(listOf("1"), QuestionHistory(listOf(async, user.copy(id = 3))).pending)
        assertEquals(emptyList<String>(), QuestionHistory(listOf(blocking, user.copy(id = 3))).pending)
        assertTrue(QuestionHistory(listOf(blocking, user.copy(id = 3))).answered("2"))

        val answered = QuestionHistory(listOf(async, user.copy(id = 3, answerTo = "1")))
        assertTrue(answered.pending.isEmpty())
        assertTrue(answered.answered("1"))
        val other = QuestionHistory(listOf(async, user.copy(id = 3, answerTo = "other")))
        assertEquals(listOf("1"), other.pending)
    }

    @Test fun `new questions replace old open questions and context tools close them`() {
        val first = ask(1, async = true)
        val newer = ask(2, async = true)
        assertEquals(listOf("2"), QuestionHistory(listOf(first, newer)).pending)
        val blocking = ask(3)
        assertEquals(listOf("3"), QuestionHistory(listOf(first, blocking)).pending)

        val summarized = QuestionHistory(listOf(blocking, boundary(4, "chat_summarized")))
        assertTrue(summarized.pending.isEmpty())
        assertTrue(summarized.answered("3"))
        val async = ask(5, async = true)
        val afterSummary = QuestionHistory(listOf(async, boundary(6, "chat_summarized")))
        assertEquals(listOf("5"), afterSummary.pending)
        val cleared = QuestionHistory(listOf(async, boundary(6, "chat_summarized"), boundary(7, "chat_cleared")))
        assertTrue(cleared.pending.isEmpty())
        assertTrue(cleared.answered("5"))
    }

    @Test fun `secret flags apply to all questions and only async replies get answer lines`() {
        val args = questionArray(JSONObject().put("question", "Argument"))
        val result = questionArray(JSONObject().put("question", "Result").put("secret", true))
        val questions = toolQuestions(JSONObject().put("questions", args), JSONObject().put("questions", result))
        assertEquals(listOf("Argument"), questions.map { it.question })
        assertTrue(questions.all { it.secret })
        val pending = PendingQuestion("q", questions)
        assertTrue(pending.secret)
        assertTrue(pending.choices.isEmpty())

        val redacted = toolQuestions(null, JSONObject().put("questions",
            questionArray(JSONObject().put("question", "Token").put("secret", "[REDACTED]"))))
        assertTrue(redacted.single().secret)
        val fromArgs = toolQuestions(JSONObject().put("questions",
            questionArray(JSONObject().put("question", "Token").put("secret", true))),
            JSONObject().put("questions", questionArray(JSONObject().put("question", "Other"))))
        assertTrue(fromArgs.all { it.secret })

        val ordinary = PendingQuestion("b", listOf(ToolQuestion("", "Continue?", emptyList())))
        assertEquals(ToolReply("b", "Yes"), ordinary.reply("Yes"))
        assertEquals("Answer to ask_user_question call a:\nYes", ordinary.copy(id = "a", async = true).reply("Yes").text)
    }

    @Test fun `secret questions cannot be accepted and async questions allow live blocks`() {
        val live = MessageContent(listOf(MessageBlock.Text("Working", false, false)))
        val secret = ask(1, argsQuestions = questionArray(JSONObject().put("question", "Token").put("secret", true)))
        assertFalse(view.copy(history = history.copy(messages = listOf(secret))).accepts(ToolReply("1", "reply")))
        val async = ask(2, async = true)
        assertTrue(view.copy(history = history.copy(messages = listOf(async), live = live))
            .accepts(ToolReply("2", "reply")))
        val blocking = ask(3)
        assertFalse(view.copy(history = history.copy(messages = listOf(blocking), live = live))
            .accepts(ToolReply("3", "reply")))
    }

    @Test fun `fresh questions omit an async question from an earlier turn`() {
        val start = ChatMessage(1, "user", TurnInput("Start").content().content())
        val async = ask(2, async = true)
        val current = history.copy(messages = listOf(start, async))
        assertEquals("2", current.freshQuestion()?.id)
        val later = history.copy(messages = listOf(start, async,
            ChatMessage(3, "user", TurnInput("Later").content().content())))
        assertNull(later.freshQuestion())
        val blocking = ask(4)
        assertEquals("4", history.copy(messages = listOf(start, async, blocking)).freshQuestion()?.id)
    }

    @Test fun `a queued answer hides only its async question until the queue drops it`() {
        fun queued(message: ChatMessage, answerTo: String): ConversationState {
            val content = JSONArray().put(JSONObject().put("type", "text")
                .put("text", "Answer to ask_user_question call $answerTo:\nYes"))
            val row = JSONObject().put("id", 4).put("busy_behavior", "queue").put("content", content)
            val event = JSONObject().put("type", "queue_update").put("queued_messages", JSONArray().put(row))
            return history.copy(messages = listOf(message)).frame("[$event]")
        }

        val answered = queued(ask(1, async = true), "1")
        assertEquals("1", answered.queue.single().answerTo)
        assertNull(answered.openQuestions())
        assertFalse(view.copy(history = answered).accepts(ToolReply("1", "Yes")))

        val other = queued(ask(1, async = true), "other")
        assertEquals("1", other.openQuestions()?.id)
        assertTrue(view.copy(history = other).accepts(ToolReply("1", "Yes")))

        val blocking = queued(ask(2), "2")
        assertEquals("2", blocking.openQuestions()?.id)

        val removed = answered.frame("""[{"type":"queue_update","queued_messages":[]}]""")
        assertEquals("1", removed.openQuestions()?.id)
        assertTrue(view.copy(history = removed).accepts(ToolReply("1", "Yes")))

        val remaining = answered.frame("""[{"type":"queue_update","queued_messages":[
            {"id":5,"busy_behavior":"queue","content":[{"type":"text","text":"Later"}]}]}]""")
        assertEquals("1", remaining.openQuestions()?.id)
        assertFalse(questionHiddenByQueue(requireNotNull(remaining.openQuestions()), true, false, remaining.shownQueue))
    }

    @Test fun `queue visibility uses the async answer row and keeps failures visible`() {
        val async = PendingQuestion("1", listOf(ToolQuestion("", "Question", emptyList())), async = true)
        val blocking = async.copy(async = false)
        fun row(answerTo: String?) = QueuedMessage(4, "queue", MessageContent(), false, answerTo = answerTo)

        assertTrue(questionHiddenByQueue(async, submitted = false, failed = false, queue = listOf(row("1"))))
        assertTrue(questionHiddenByQueue(async, submitted = true, failed = false, queue = listOf(row("1"))))
        assertFalse(questionHiddenByQueue(async, submitted = true, failed = false, queue = listOf(row(null))))
        assertFalse(questionHiddenByQueue(async, submitted = true, failed = false, queue = listOf(row("other"))))
        assertFalse(questionHiddenByQueue(async, submitted = true, failed = true, queue = emptyList()))
        assertFalse(questionHiddenByQueue(blocking, submitted = true, failed = true, queue = listOf(row(null))))
        assertTrue(questionHiddenByQueue(blocking, submitted = true, failed = false, queue = listOf(row(null))))
        assertFalse(questionHiddenByQueue(blocking, submitted = false, failed = false, queue = listOf(row(null))))
    }

    @Test fun `a pending answer row keeps its question and disappears on failure`() {
        val state = history.copy(messages = listOf(ask(1, async = true)))
        val asked = requireNotNull(state.openQuestions())
        val pending = state.pending.send(
            TurnInput("Answer to ask_user_question call 1:\nYes"), afterTurn = true, active = true, stored = emptyList())
        val row = pending.queue(emptyList()).single()
        assertEquals("1", row.answerTo)
        assertTrue(questionHiddenByQueue(asked, submitted = false, failed = false, queue = pending.queue(emptyList())))

        val failed = pending.failed(row.id)
        assertTrue(failed.queue(emptyList()).isEmpty())
        assertFalse(questionHiddenByQueue(asked, submitted = true, failed = true, queue = failed.queue(emptyList())))
    }

    @Test fun `async results in reverse order leave only the second question open`() {
        val first = ask(1, async = true)
        val second = ask(2, async = true)
        val results = linkedMapOf(
            "2" to second.content.results.getValue("2"),
            "1" to first.content.results.getValue("1"),
        )
        val message = ChatMessage(3, "assistant", MessageContent(
            blocks = first.content.blocks + second.content.blocks, results = results))
        assertEquals(listOf("2"), QuestionHistory(listOf(message)).pending)
        assertEquals("2", history.copy(messages = listOf(message)).openQuestions()?.id)
    }

}
