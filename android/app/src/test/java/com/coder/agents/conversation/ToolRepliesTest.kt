package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatStatus
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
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
    private fun call(id: String, name: String = "ask_user_question") = ChatMessage(id.toLong(), "assistant",
        MessageContent(listOf(MessageBlock.Tool(id, name, null, false)), mapOf(id to ToolResult(null, false, false, ""))))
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
}
