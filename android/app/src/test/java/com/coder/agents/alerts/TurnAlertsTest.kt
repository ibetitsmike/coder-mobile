package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.ChatRecord
import com.coder.agents.conversation.ConversationState
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.TurnInput
import java.time.Instant
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TurnAlertsTest {
    private val alerts = TurnAlerts("me")
    private val origin = "https://coder.example.com".toHttpUrl()
    private val working = ChatSummary("chat", "Build", ChatStatus.Running, Instant.EPOCH, ownerId = "me", lastTurn = "Old result")
    private val waiting = working.copy(status = ChatStatus.Waiting, updatedAt = Instant.ofEpochSecond(1))
    private val error = waiting.copy(status = ChatStatus.Error, error = "  Broken  ")
    private val raw = JSONObject("""{"id":"chat","owner_id":"me","title":"Build","status":"waiting",
        "updated_at":"1970-01-01T00:00:01Z","last_model_config_id":"model","last_reasoning_effort":"high",
        "mcp_server_ids":["server"]}""")
    private val page = JSONObject("""{"messages":[
        {"id":2,"role":"tool","content":[{"type":"tool-result","tool_call_id":"q","result":{}}]},
        {"id":1,"role":"assistant","content":[{"type":"tool-call","tool_name":"ask_user_question","tool_call_id":"q",
        "args":{"questions":[{"question":"Proceed?","options":[{"label":"Yes"},{"label":"No"},{"label":"Other"}]}]}}]}]}
    """)

    private val planPage = JSONObject("""{"messages":[
        {"id":2,"role":"tool","content":[{"type":"tool-result","tool_call_id":"p","result":{}}]},
        {"id":1,"role":"assistant","content":[{"type":"tool-call","tool_name":"propose_plan","tool_call_id":"p","args":{}}]}]}
    """)

    @Test fun `seed does not announce old failures or idle chats and filters non-owned rows`() {
        for (chat in listOf(working.copy(ownerId = "other"), working.copy(parentId = "parent"), working.copy(archived = true),
            working.copy(id = "../chat"))) assertNull(alerts.update(chat))
        assertNull(alerts.update(error)?.kind)
        assertNull(alerts.update(waiting)?.kind)
        assertNull(alerts.update(working))
        assertEquals(NotificationKind.Failures, alerts.update(error, "status_change")?.kind)
        assertNull(alerts.update(error, "status_change"))
    }

    @Test fun `only an actual running turn can finish and the old label is never its result`() {
        assertEquals(NotificationKind.Working, alerts.update(working)?.kind)
        assertNull(alerts.update(working, "status_change"))
        val finished = alerts.update(waiting, "status_change")!!
        assertEquals(NotificationKind.Finishes, finished.kind)
        assertNull(finished.body)
        assertEquals("Done", alerts.update(waiting.copy(lastTurn = "Done"), "summary_change")?.body)
        assertEquals("Broken", alerts.update(error, "status_change")?.body)
        assertNull(alerts.update(working, "status_change"))
        assertNull(alerts.update(error, "deleted")!!.kind)
        assertNull(alerts.update(error, "title_change"))
    }

    @Test fun `older events keep the stored turn until a stale deletion retires it`() {
        val turn = alerts.update(working)!!
        assertEquals("Renamed", alerts.update(working.copy(title = "Renamed"), "title_change")?.title)
        val older = working.copy(updatedAt = Instant.EPOCH.minusSeconds(1), status = ChatStatus.Waiting, lastTurn = "Stale")
        for (event in listOf(null, "status_change", "summary_change", "title_change")) assertNull(alerts.update(older, event))
        assertEquals(turn.copy(title = "Renamed"), alerts["chat"])
        assertEquals(turn.copy(title = "Renamed", kind = null), alerts.update(older, "deleted"))
        assertNull(alerts["chat"])
    }

    @Test fun `interrupting stops completion alerts and pending dynamic tools only signal needs you`() {
        alerts.update(working)
        assertEquals(NotificationKind.Working, alerts.update(working.copy(status = ChatStatus.Interrupting))?.kind)
        assertNull(alerts.update(waiting)!!.kind)
        val pending = waiting.copy(status = ChatStatus.RequiresAction)
        assertEquals(NotificationKind.NeedsYou, alerts.update(pending, "action_required")?.kind)
        assertNull(alerts.update(pending, "status_change"))
        assertNull(alerts.update(pending.copy(archived = true))!!.kind)
    }

    @Test fun `a new requires_action status alerts without a payload and duplicate events do not`() {
        alerts.update(waiting)
        val pending = waiting.copy(status = ChatStatus.RequiresAction)
        assertEquals(NotificationKind.NeedsYou, alerts.update(pending, "status_change")?.kind)
        assertNull(alerts.update(pending, "status_change"))
        assertNull(alerts.update(pending, "action_required"))
    }

    @Test fun `working tags are stable while action keys stay random`() {
        val turn = alerts.update(working)!!
        val first = ChatAlert(turn)
        val second = ChatAlert(turn)
        assertEquals(chatAlertKey("chat"), first.tag)
        assertEquals(first.tag, second.tag)
        assertNotEquals(first.key, second.key)
        val finished = ChatAlert(Turn("chat", "Build", ChatStatus.Waiting, Instant.EPOCH, null, NotificationKind.Finishes))
        assertEquals(finished.key, finished.tag)
    }

    @Test fun `refreshing a working chat keeps its notification and live step but retires stale actions`() {
        val original = ChatAlert(alerts.update(working)!!, step = "Reviewing files")
        val renamed = original.refreshed(alerts.update(working.copy(title = "Review"), "title_change")!!)
        assertEquals(original.key, renamed.key)
        assertEquals("Review", renamed.title)

        val newer = working.copy(title = "Review", updatedAt = Instant.ofEpochSecond(2))
        val refreshed = renamed.refreshed(alerts.update(newer)!!)
        assertEquals(original.tag, refreshed.tag)
        assertNotEquals(original.key, refreshed.key)
        assertEquals(original.body, refreshed.body)
        assertEquals(newer.updatedAt, refreshed.turn.updated)
        assertNull(alerts.update(newer, "status_change"))
    }

    private val record = ChatRecord("Chat", ChatStatus.Running, false, null, null, owned = true)

    private fun step(
        type: String = "text",
        commentary: Boolean = true,
        row: ChatRecord = record,
        text: String = " Checking branches \nMore details",
    ): String? {
        val frame = """[{"type":"message_part","message_part":{"part":{"type":"$type","narration":$commentary,
            "text":${JSONObject.quote(text)}}}}]"""
        return ConversationView(ConversationState.seed("chat", page).frame(frame), row).workingStep()
    }

    @Test fun `editing a prompt suppresses the superseded working step until rollback`() {
        val frame = """[{"type":"message_part","message_part":{"part":{"type":"text","narration":true,"text":"Checking"}}}]"""
        val state = ConversationState.seed("chat", JSONObject("""{"messages":[{"id":5,"role":"user"}]}""")).frame(frame)
        val pending = state.pending.edit(5, TurnInput("Replacement"))
        assertEquals("Checking", ConversationView(state, record).workingStep())
        assertNull(ConversationView(state.copy(pending = pending), record).workingStep())
        val restored = state.copy(pending = pending.failed(state.pending.nextId))
        assertEquals("Checking", ConversationView(restored, record).workingStep())
    }

    @Test fun `working step uses provider narration but not reasoning or answer text`() {
        assertEquals("Checking branches", step())
        assertNull(step(commentary = false))
        assertNull(step(type = "reasoning"))
        assertNull(step(row = record.copy(owned = false)))
        assertNull(step(row = record.copy(archived = true)))
        assertNull(step(row = record.copy(status = ChatStatus.Waiting)))
    }

    @Test fun `working step trims the narration line before capping at 160 characters`() {
        val line = "a".repeat(159)
        assertEquals(line, step(text = " $line "))
        assertEquals("${line}b", step(text = " ${line}b"))
        assertEquals("${line}b", step(text = " ${line}bc"))
    }

    @Test fun `pending reports a plan until the user answers it`() {
        val pending = ConversationState.seed("chat", planPage).pending()!!
        assertNull(pending.question)
        assertTrue(pending.plan)
        planPage.getJSONArray("messages").put(JSONObject(
            """{"id":3,"role":"user","content":[{"type":"text","text":"Implement"}]}"""))
        assertNull(ConversationState.seed("chat", planPage).pending())

        val turn = Turn("chat", "Build", ChatStatus.Waiting, Instant.EPOCH, "Done", NotificationKind.Finishes, "Done")
        val alert = ChatAlert(turn, plan = true)
        assertEquals(NotificationKind.NeedsYou, alert.kind)
        assertNull(alert.body)
    }

    private fun asyncQuestionPage(async: Boolean = true): JSONObject {
        val result = JSONObject(page.toString())
        val messages = result.getJSONArray("messages")
        val questions = messages.getJSONObject(1).getJSONArray("content").getJSONObject(0)
            .getJSONObject("args").getJSONArray("questions")
        messages.getJSONObject(0).getJSONArray("content").getJSONObject(0).getJSONObject("result")
            .put("questions", questions).put("async", async)
        return result
    }

    private fun userMessage(id: Int, text: String) = JSONObject().put("id", id).put("role", "user")
        .put("content", JSONArray().put(JSONObject().put("type", "text").put("text", text)))

    @Test fun `pending keeps an open async question after an automatic message`() {
        val asyncPage = asyncQuestionPage()
        val messages = asyncPage.getJSONArray("messages")
        messages.put(userMessage(3, "Automatic"))
        messages.put(JSONObject("""{"id":4,"role":"assistant","content":[{"type":"text","text":"Working"}]}"""))
        val state = ConversationState.seed("chat", asyncPage)
        assertEquals("q", state.pending()?.question?.id)
        assertNull(state.pending { it == "q" })
    }

    @Test fun `pending ignores answered and replaced questions`() {
        val answeredPage = asyncQuestionPage()
        answeredPage.getJSONArray("messages").put(
            userMessage(3, "Answer to ask_user_question call q:\nYes"))
        assertNull(ConversationState.seed("chat", answeredPage).pending())

        val replacedPage = asyncQuestionPage()
        val messages = replacedPage.getJSONArray("messages")
        val questions = messages.getJSONObject(1).getJSONArray("content").getJSONObject(0)
            .getJSONObject("args").getJSONArray("questions")
        messages.put(JSONObject().put("id", 4).put("role", "tool")
            .put("content", JSONArray().put(JSONObject().put("type", "tool-result")
                .put("tool_call_id", "new").put("result", JSONObject().put("questions", questions).put("async", true)))))
        messages.put(JSONObject().put("id", 3).put("role", "assistant")
            .put("content", JSONArray().put(JSONObject().put("type", "tool-call")
                .put("tool_name", "ask_user_question").put("tool_call_id", "new")
                .put("args", JSONObject().put("questions", questions)))))
        assertEquals("new", ConversationState.seed("chat", replacedPage).pending()?.question?.id)
    }

    @Test fun `pending ignores announced for a blocking question`() {
        assertEquals("q", ConversationState.seed("chat", page).pending { true }?.question?.id)
    }

    @Test fun `pending has no question when its answer is queued`() {
        val queuedPage = asyncQuestionPage()
        val content = JSONArray().put(JSONObject().put("type", "text")
            .put("text", "Answer to ask_user_question call q:\nYes"))
        val row = JSONObject().put("id", 3).put("busy_behavior", "queue").put("content", content)
        queuedPage.put("queued_messages", JSONArray().put(row))
        assertNull(ConversationState.seed("chat", queuedPage).pending())
    }

    @Test fun `failed incomplete and already answered questions have no quick actions`() {
        fun question() = ConversationState.seed("chat", page).question()
        assertEquals(listOf("Yes", "No"), question()?.choices)
        val messages = page.getJSONArray("messages")
        val result = messages.getJSONObject(0).getJSONArray("content").getJSONObject(0)
        result.put("is_error", true)
        assertNull(question())
        result.put("is_error", false)
        messages.put(JSONObject("""{"id":3,"role":"user","content":[{"type":"text","text":"Yes"}]}"""))
        assertNull(question())
        messages.remove(2)
        messages.remove(0)
        assertNull(question())
    }

    private fun resultPage(questions: String) = JSONObject("""{"messages":[
        {"id":2,"role":"tool","content":[{"type":"tool-result","tool_call_id":"q","result":{"questions":[$questions]}}]},
        {"id":1,"role":"assistant","content":[{"type":"tool-call","tool_name":"ask_user_question","tool_call_id":"q","args":{}}]}]}
    """)

    @Test fun `even an exact match cannot submit a partial answer to multiple questions`() = runBlocking {
        val multi = resultPage("""
            {"question":"Proceed?","options":[{"label":"Yes"},{"label":"No"}]},
            {"question":"Which branch?","options":[{"label":"Main"}]}
        """)
        val question = ConversationState.seed("chat", multi).question()!!
        assertEquals(listOf("Proceed?", "Which branch?"), question.questions.map { it.question })
        assertTrue(question.choices.isEmpty())
        val sent = mutableListOf<Request>()
        val result = perform(ChatAction.Answer("chat", question.id, "Yes"), "me", origin, {
            if (it.encodedPath.endsWith("messages")) multi.toString() else raw.toString()
        }) { sent += it }
        assertEquals(ActionResult.Outdated, result)
        assertTrue(sent.isEmpty())
    }

    @Test fun `notification choices keep offered order and drop duplicates blanks and other`() {
        val options = resultPage("""{"question":"Proceed?","options":[
            {"label":"Yes"},{"label":"No"},{"label":"Branch"},{"label":"Yes"},{"label":"Other"},{"label":"  "}]}
        """)
        assertEquals(listOf("Yes", "No", "Branch"), ConversationState.seed("chat", options).question()?.choices)
    }

    @Test fun `stop sends for a newer running chat and rejects idle or ineligible chats`() = runBlocking {
        val sent = mutableListOf<Request>()
        suspend fun stop() = perform(ChatAction.Stop("chat"), "me", origin, { raw.toString() }) { sent += it }
        assertEquals(ActionResult.Outdated, stop())
        assertTrue(sent.isEmpty())
        raw.put("status", "running")
        raw.put("updated_at", Instant.ofEpochSecond(2).toString())
        assertEquals(ActionResult.Sent, stop())
        assertEquals(1, sent.size)
        assertEquals("/api/v2/chats/chat/interrupt", sent.single().url.encodedPath)
        for ((key, value) in listOf("id" to "another", "archived" to true, "owner_id" to "other", "parent_chat_id" to "p")) {
            val before = raw.opt(key)
            raw.put(key, value)
            assertEquals(ActionResult.Outdated, stop())
            assertEquals(1, sent.size)
            raw.put(key, before)
        }
    }

    @Test fun `read send and blank answer failures are explicit`() = runBlocking {
        val sent = mutableListOf<Request>()
        assertEquals(ActionResult.Failed, perform(ChatAction.Stop("chat"), "me", origin, {
            throw IllegalStateException("read")
        }) { sent += it })
        assertTrue(sent.isEmpty())

        raw.put("status", "running")
        assertEquals(ActionResult.Failed, perform(ChatAction.Stop("chat"), "me", origin, { raw.toString() }) {
            sent += it
            throw IllegalStateException("send")
        })
        assertEquals(1, sent.size)

        raw.put("status", "waiting")
        val question = ConversationState.seed("chat", page).question()!!
        assertEquals(ActionResult.Failed, perform(ChatAction.Answer("chat", question.id, "  "), "me", origin, {
            if (it.encodedPath.endsWith("messages")) page.toString() else raw.toString()
        }) { sent += it })
        assertEquals(1, sent.size)
    }

    @Test fun `answer validates the current question and sends current settings`() = runBlocking {
        val question = ConversationState.seed("chat", page).question()!!
        val sent = mutableListOf<Request>()
        suspend fun send(text: String, id: String = question.id, current: JSONObject = page) =
            perform(ChatAction.Answer("chat", id, text), "me", origin, {
                if (it.encodedPath.endsWith("messages")) current.toString() else raw.toString()
            }) { sent += it }

        assertEquals(ActionResult.Failed, send("  "))
        assertTrue(sent.isEmpty())
        assertEquals(ActionResult.Outdated, send("Yes", "another"))
        assertTrue(sent.isEmpty())

        val multi = resultPage("""
            {"question":"Proceed?","options":[{"label":"Yes"}]},
            {"question":"Which branch?","options":[{"label":"Main"}]}
        """)
        assertEquals(ActionResult.Outdated, send("Yes", question.id, multi))
        assertTrue(sent.isEmpty())

        val answered = JSONObject(page.toString())
        answered.getJSONArray("messages").put(JSONObject(
            """{"id":3,"role":"user","content":[{"type":"text","text":"Yes"}]}"""))
        assertEquals(ActionResult.Outdated, send("Yes", question.id, answered))
        assertTrue(sent.isEmpty())

        for (status in listOf("running", "interrupting", "requires_action")) {
            raw.put("status", status)
            assertEquals(ActionResult.Outdated, send("Yes"))
            assertTrue(sent.isEmpty())
        }
        raw.put("status", "waiting")

        for (answer in listOf("Yes", "Use a different branch")) {
            assertEquals(ActionResult.Sent, send(answer))
            val request = sent.last()
            assertEquals("/api/v2/chats/chat/messages", request.url.encodedPath)
            val body = JSONObject(Buffer().also { request.body!!.writeTo(it) }.readUtf8())
            assertEquals(answer, body.getJSONArray("content").getJSONObject(0).getString("text"))
            assertEquals("model", body.getString("model_config_id"))
            assertEquals("high", body.getString("reasoning_effort"))
            assertEquals("server", body.getJSONArray("mcp_server_ids").getString(0))
            assertTrue(!body.has("busy_behavior"))
        }
        assertEquals(2, sent.size)
    }

    @Test fun `answers use async protocol and reject secret or blocking work`() = runBlocking {
        val sent = mutableListOf<Request>()
        val asyncPage = JSONObject(page.toString())
        val asyncMessages = asyncPage.getJSONArray("messages")
        val argsQuestions = asyncMessages.getJSONObject(1).getJSONArray("content").getJSONObject(0)
            .getJSONObject("args").getJSONArray("questions")
        val asyncResult = asyncMessages.getJSONObject(0).getJSONArray("content").getJSONObject(0)
            .getJSONObject("result")
        asyncResult.put("questions", argsQuestions).put("async", true)
        raw.put("status", "running")
        suspend fun answer(current: JSONObject) = perform(ChatAction.Answer("chat", "q", "Yes"), "me", origin, {
            if (it.encodedPath.endsWith("messages")) current.toString() else raw.toString()
        }) { sent += it }

        assertEquals(ActionResult.Sent, answer(asyncPage))
        assertEquals(1, sent.size)
        val body = JSONObject(Buffer().also { sent.single().body!!.writeTo(it) }.readUtf8())
        assertEquals("Answer to ask_user_question call q:\nYes",
            body.getJSONArray("content").getJSONObject(0).getString("text"))
        assertEquals(ActionResult.Outdated, answer(page))
        assertEquals(1, sent.size)

        val secretPage = JSONObject(page.toString())
        val secretResult = secretPage.getJSONArray("messages").getJSONObject(0).getJSONArray("content")
            .getJSONObject(0).getJSONObject("result")
        secretResult.put("questions", JSONArray().put(JSONObject().put("question", "Token").put("secret", true)))
        raw.put("status", "waiting")
        assertEquals(ActionResult.Outdated, answer(secretPage))
        assertEquals(1, sent.size)
    }

    private fun nestedPage() = """{"messages":[
        {"id":1,"role":"user","content":[{"type":"text","text":"Set up"}]},
        {"id":2,"role":"assistant","content":[{"type":"tool-call","tool_call_id":"call-bash",
            "tool_name":"bash","args":{"command":"coder tool ask_user_question"}}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"call-bash",
            "tool_name":"bash","result":{}}]}]}"""

    private fun nestedJournal() = """{"calls":[{
        "key":{"chat_id":"chat","assistant_message_id":2,"provider_call_id":"call-bash",
            "request_id":"00000000-0000-4000-8000-000000000001"},
        "tool_id":"builtin:ask_user_question","state":"completed","seq":1,
        "input":{"questions":[{"question":"Nested question?","options":[{"label":"Yes"}]}]},
        "user_result":{"questions":[{"question":"Nested question?","options":[{"label":"Yes"}]}],"async":true},
        "result":{"status":"completed"}}]}"""

    @Test fun `an alert answer to a nested async question uses its call line`() = runBlocking {
        val sent = mutableListOf<Request>()
        raw.put("status", "running")
        val result = perform(ChatAction.Answer("chat", "00000000-0000-4000-8000-000000000001", "Yes"),
            "me", origin, { url ->
                when {
                    url.encodedPath.endsWith("/nested-calls") -> nestedJournal()
                    url.encodedPath.endsWith("/messages") -> nestedPage()
                    else -> raw.toString()
                }
            }) { sent += it }
        assertEquals(ActionResult.Sent, result)
        val body = JSONObject(Buffer().also { sent.single().body!!.writeTo(it) }.readUtf8())
        assertEquals("Answer to ask_user_question call 00000000-0000-4000-8000-000000000001:\nYes",
            body.getJSONArray("content").getJSONObject(0).getString("text"))
    }
}
