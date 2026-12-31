package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ConversationStateTest {
    private fun seed(name: String) = ConversationState.seed("100000d0-0000-4000-8000-000000000208", ReplayFixtures.page(name))

    private fun ConversationState.feed(frames: List<String>) = frames.fold(this) { state, frame -> state.frame(frame) }
    private fun ConversationState.applyEvent(json: String) = frame("[$json]")

    private val empty = ConversationState("root", emptyList(), emptyList(), false, 1)
    private val delta = """{"type":"message_part","message_part":{"part":{"type":"text","text":"new"}}}"""
    private fun message(id: Int, text: String) = """{"type":"message","message":{"id":$id,"role":"assistant",
        "content":[{"type":"text","text":"$text"}]}}"""

    @Test fun `a part for another chat returns the same state`() {
        val part = """{"type":"message_part","chat_id":"other","message_part":{"part":{"type":"text","text":"ignored"}}}"""
        assertSame(empty, empty.applyEvent(part))
    }

    @Test fun `arrived contains new messages only for the frame that caught up`() {
        val caughtUp = empty.applyEvent("""{"type":"status","status":{"status":"running"}}""")
        val withMessage = caughtUp.frame("[${message(31, "first")}]")
        assertEquals(listOf(31L), withMessage.arrived.map { it.id })
        assertTrue(withMessage.applyEvent(delta).arrived.isEmpty())
    }

    @Test fun `arrived follows replacements and history resets in one frame`() {
        val caughtUp = empty.applyEvent("""{"type":"status","status":{"status":"running"}}""")
        val state = caughtUp.frame("[${message(31, "first")},${message(31, "second")},${message(32, "removed")}," +
            """{"type":"history_reset","snapshot_version":2,"history_reset":{"from_message_id":32}}]""")
        assertEquals(listOf(31L), state.arrived.map { it.id })
        assertEquals("second", (state.arrived.single().content.blocks.single() as MessageBlock.Text).value)
        assertEquals(listOf(31L), state.messages.map { it.id })
    }

    @Test fun `a reopened frame keeps a missed question before catch up status and error`() {
        val questions = """[{"question":"Which database?","options":[{"label":"Postgres"}]}]"""
        val missed = """{"type":"message","message":{"id":31,"role":"assistant","content":[
            {"type":"tool-call","tool_call_id":"q","tool_name":"ask_user_question","args":{"questions":$questions}},
            {"type":"tool-result","tool_call_id":"q","tool_name":"ask_user_question","result":{"questions":$questions}}
        ]}}"""
        val status = """{"type":"status","status":{"status":"waiting"}}"""
        val error = """{"type":"error","error":{"message":"failed"}}"""
        val state = empty.reopened().frame("[$missed,$status,$error]")
        assertEquals(listOf(31L), state.messages.map { it.id })
        assertEquals("Which database?", state.openQuestions()?.questions?.single()?.question)
        assertTrue(state.catchUpDone)
    }

    @Test fun `direct and reconnect after partial tool or answer produce the same unique durable transcript`() {
        val initial = seed("turn-tools")
        val frames = ReplayFixtures.frames("turn-tools")
        assertEquals(40, frames.size)
        assertEquals(38, ReplayFixtures.frames("reconnect").size)
        assertEquals(7L, initial.version)
        val direct = initial.feed(frames)
        assertEquals(listOf(792284L, 792290L, 792291L, 792293L, 792294L, 792298L, 792299L, 792304L, 792305L, 792310L),
            direct.messages.map { it.id })
        assertEquals(23L, direct.version)
        assertEquals(ChatStatus.Waiting, direct.status)
        assertEquals(MessageContent(), direct.live)
        val calls = direct.messages.flatMap { it.content.blocks }.filterIsInstance<MessageBlock.Tool>()
        val results = direct.messages.flatMap { it.content.results.entries }.associate { it.toPair() }
        assertEquals(listOf("execute", "read_file", "edit_files"), calls.map { it.name })
        assertEquals(calls.map { it.id }.toSet(), results.keys)
        assertTrue(results.values.all { !it.failed && !it.streaming && it.value != null })
        for (cut in listOf(4, 31)) {
            val partial = initial.feed(frames.take(cut + 1))
            assertTrue(partial.live.blocks.isNotEmpty())
            val opened = partial.reopened()
            assertEquals(MessageContent(), opened.live)
            assertEquals(if (cut == 4) 8L else 21L, opened.version)
            assertEquals(direct, opened.feed(ReplayFixtures.frames("reconnect")))
        }
    }

    @Test fun `partial arguments turn into a complete call then a durable assistant message`() {
        val frames = ReplayFixtures.frames("turn-tools")
        val partial = seed("turn-tools").feed(frames.take(5))
        val call = partial.live.blocks.filterIsInstance<MessageBlock.Tool>().single()
        assertEquals("call_sample_032", call.id)
        assertTrue(call.args!!.acceptsDelta)
        val full = partial.frame(frames[5])
        val ready = full.live.blocks.filterIsInstance<MessageBlock.Tool>().single()
        assertFalse(ready.args!!.acceptsDelta)
        assertTrue(JSONObject(ready.args.raw).has("command"))
        val committed = full.frame(frames[6])
        assertEquals(11L, committed.version)
        assertEquals(792293L, committed.messages.last().id)
        assertEquals(MessageContent(), committed.live)
    }

    @Test fun `out of order inserts replace by id and replays keep the same history list`() {
        fun event(id: Int, text: String) = """{"type":"message","message":{"id":$id,"role":"user",
            "content":[{"type":"text","text":"$text"}]}}"""
        val state = empty.frame("[${event(8, "old")},${event(2, "early")},${event(8, "new")},${event(6, "middle")}]")
        assertEquals(listOf(2L, 6L, 8L), state.messages.map { it.id })
        assertEquals("new", (state.messages.last().content.blocks.single() as MessageBlock.Text).value)
        assertSame(state.messages, state.applyEvent(event(8, "new")).messages)
    }

    @Test fun `text grows in the live tail until one durable assistant row replaces it`() {
        val frames = ReplayFixtures.frames("turn-text")
        var state = seed("turn-text").feed(frames.take(3))
        val ids = state.messages
        var text = ""
        for (frame in frames.subList(3, 9)) {
            state = state.frame(frame)
            assertSame(ids, state.messages)
            val next = state.live.blocks.filterIsInstance<MessageBlock.Text>().filterNot { it.reasoning }.joinToString("") { it.value }
            assertTrue(next.startsWith(text))
            text = next
        }
        assertTrue(text.isNotEmpty())
        state = state.feed(frames.drop(9))
        assertEquals(listOf(792284L, 792290L), state.messages.map { it.id })
        assertEquals(text, state.messages.last().content.blocks.filterIsInstance<MessageBlock.Text>().single { !it.reasoning }.value)
        assertEquals(MessageContent(), state.live)
        assertEquals(ChatStatus.Waiting, state.status)
    }

    @Test fun `history reset removes only its tail and rejects an older page crossing the edit`() {
        val original = seed("turn-tools")
        val reset = """{"type":"history_reset","snapshot_version":10,"history_reset":{"from_message_id":792290}}"""
        val edited = original.applyEvent(reset)
        assertEquals(listOf(792284L), edited.messages.map { it.id })
        val page = JSONObject("""{"messages":[{"id":12,"role":"user"}],"has_more":true,"snapshot_version":90}""")
        assertSame(edited, edited.older(page, original))
        val loaded = edited.older(page, edited)
        assertEquals(listOf(12L, 792284L), loaded.messages.map { it.id })
        assertEquals(10L, loaded.version)
        val next = loaded.applyEvent("""{"type":"message","message":{"id":792291,"role":"assistant"},"snapshot_version":11}""")
        assertEquals(next, next.applyEvent(reset))
    }

    @Test fun `an older page without messages or a turn start keeps the known turn start`() {
        val state = ConversationState.seed("root", JSONObject(
            """{"messages":[{"id":10,"role":"user","content":[]}],"has_more":true,
            "snapshot_version":1,"turn_start_id":10}"""))
        val noMessages = JSONObject("""{"messages":[],"has_more":true,"snapshot_version":1,
            "turn_start_id":9}""")
        assertEquals(10L, state.older(noMessages, state).turnStartId)
        val noTurnStart = JSONObject("""{"messages":[{"id":9,"role":"user","content":[]}],
            "has_more":true,"snapshot_version":1}""")
        assertEquals(10L, state.older(noTurnStart, state).turnStartId)
    }

    @Test fun `independent child status does not advance the parent cursor or reorder the queue`() {
        val state = empty.frame("""[{"type":"queue_update","snapshot_version":4,"queued_messages":[
            {"id":10,"busy_behavior":"steer","content":[]},{"id":7,"busy_behavior":"queue","content":[]}]},
            {"type":"status","chat_id":"child","status":{"status":"future"},"snapshot_version":20},
            {"type":"message_part","chat_id":"child","message_part":{"part":{"type":"text","text":"ignored"}}}]""")
        assertEquals(4L, state.version)
        assertEquals(listOf(10L, 7L), state.queue.map { it.id })
        assertEquals(ChatStatus.Unknown("future"), state.subagentStatus["child"])
        assertNull(state.status)
        assertTrue(state.live.blocks.isEmpty())
        assertTrue(state.applyEvent("""{"type":"queue_update"}""").queue.isEmpty())
    }

    @Test fun `late parts retry error and new preview obey turn boundaries`() {
        val done = empty.applyEvent("""{"type":"status","status":{"status":"paused"}}""")
        assertEquals(done, done.applyEvent(delta))
        val working = done.applyEvent("""{"type":"status","status":{"status":"running"}}""").applyEvent(delta)
        assertFalse(working.live.blocks.isEmpty())
        val retry = working.applyEvent("""{"type":"retry","retry":{"attempt":0,"error":" temporary "}}""")
        assertEquals(TurnRetry(1, "temporary", null), retry.retry)
        assertEquals(MessageContent(), retry.live)
        assertNull(retry.reopened().retry)
        val failed = retry.applyEvent("""{"type":"error","error":{"message":"failed"}}""")
        assertEquals("failed", failed.error?.message)
        assertNull(failed.retry)
        val after = failed.frame("""[{"type":"message","message":{"id":12,"role":"assistant"}},$delta]""")
        assertEquals("new", (after.live.blocks.single() as MessageBlock.Text).value)
        assertNull(after.applyEvent("""{"type":"status","status":{"status":"waiting"}}""").error)
    }

    @Test fun `invalid batch does not partially commit and future events and parts do not crash`() {
        assertThrows(JSONException::class.java) {
            empty.frame("""[{"type":"message","snapshot_version":10,"message":{"id":1,"role":"user"}},{}]""")
        }
        assertEquals(1L, empty.version)
        assertTrue(empty.messages.isEmpty())
        val future = empty.frame("""[{"type":"future"},{"type":"message","message":{"id":5,"role":"new_role",
            "content":[{"type":"future_block"}]}}]""")
        assertEquals(MessageBlock.Reference("future_block", "future_block"), future.messages.single().content.blocks.single())
    }

    @Test fun `streamed tool content accepts arbitrary JSON and resets transient output`() {
        fun part(fields: String) = JSONObject("""{"tool_call_id":"call","tool_name":"future",$fields}""")
        var body = MessageContent()
        fun add(fields: String) { body = body.append(part(fields), streaming = true) }
        add(""""type":"tool-call","args_delta":"[1"""")
        add(""""type":"tool-call","args_delta":",2]"""")
        assertEquals("[1,2]", (body.blocks.single() as MessageBlock.Tool).args?.raw)
        add(""""type":"tool-result","result_delta":"partial","reasoning_delta":"r"""")
        assertTrue(body.results.getValue("call").streaming)
        add(""""type":"tool-result","result_reset":true""")
        assertTrue(body.results.isEmpty())
        add(""""type":"tool-result","result":[true,2],"is_error":true""")
        assertEquals(ToolResult(Payload("[true,2]", false), true, false, "", name = "future"), body.results.getValue("call"))
    }

    @Test fun `answer lines stay out of shown content but remain in drafts and server rows`() {
        val answer = "Answer to ask_user_question call q:\nYes"
        fun part() = JSONObject().put("type", "text").put("text", answer)
        val page = JSONObject()
            .put("messages", JSONArray().put(JSONObject().put("id", 4).put("role", "user")
                .put("content", JSONArray().put(part()))))
            .put("queued_messages", JSONArray().put(JSONObject().put("id", 8).put("busy_behavior", "queue")
                .put("content", JSONArray().put(part()))))
        val state = ConversationState.seed("chat", page)
        val message = state.messages.single()
        assertEquals("q", message.answerTo)
        assertEquals("Yes", (message.content.blocks.single() as MessageBlock.Text).value)
        assertEquals(answer, message.draft?.text)
        assertEquals(answer, message.server?.json?.getJSONArray("content")?.getJSONObject(0)?.getString("text"))
        val queued = state.queue.single()
        assertEquals("Yes", (queued.content.blocks.single() as MessageBlock.Text).value)
        assertEquals(answer, queued.draft?.text)
        assertEquals(answer, queued.server?.json?.getJSONArray("content")?.getJSONObject(0)?.getString("text"))
    }

    @Test fun `optimistic answers and prompt history omit the protocol line`() {
        val answer = "Answer to ask_user_question call q:\nYes"
        val pending = PendingTurns.seed(emptyList(), emptyList())
            .send(TurnInput(answer), false, false, emptyList())
        val message = pending.messages(emptyList()).single()
        assertEquals("q", message.answerTo)
        assertEquals("Yes", (message.content.blocks.single() as MessageBlock.Text).value)
        val prompts = JSONObject().put("prompts", JSONArray()
            .put(JSONObject().put("text", "plain"))
            .put(JSONObject().put("text", answer))).toString()
        assertEquals(listOf("plain"), parsePrompts(prompts))
    }

    private val nestedId = "00000000-0000-4000-8000-000000000001"

    private fun nestedCall() = NestedCall(nestedId, 2, "call-bash", 1, "ask_user_question", true,
        Payload("""{"questions":[{"question":"Which database?","options":[{"label":"Postgres"}]}]}""", false),
        Payload("""{"questions":[{"question":"Which database?","options":[{"label":"Postgres"}]}],"async":true}""", false),
        false)

    private fun nestedPage() = JSONObject("""{"messages":[
        {"id":1,"role":"user","content":[{"type":"text","text":"Set up"}]},
        {"id":2,"role":"assistant","content":[{"type":"tool-call","tool_call_id":"call-bash",
            "tool_name":"bash","args":{"command":"coder tool ask_user_question"},
            "created_at":"2026-03-09T12:00:20Z"}]},
        {"id":3,"role":"tool","content":[{"type":"tool-result","tool_call_id":"call-bash",
            "tool_name":"bash","result":{"questions":[{"question":"Which database?",
            "options":[{"label":"Postgres"}]}],"async":true},
            "created_at":"2026-03-09T12:00:30Z"}]}]}""")

    @Test fun `a message sent again keeps its nested question`() {
        val call = nestedCall()
        val merged = ConversationState.seed("chat", nestedPage()).withNested(
            NestedRead(call.messageId, setOf(call.bashId)), listOf(call))
        val event = JSONObject().put("type", "message").put("message", merged.messages[1].server!!.json).toString()
        val resent = merged.frame("[$event]")
        assertEquals("Which database?", resent.openQuestions()?.questions?.single()?.question)
        assertEquals(1, resent.messages[1].content.blocks.count {
            it is MessageBlock.Tool && it.id == call.id
        })
    }

    @Test fun `a nested block moves later work summary keys`() {
        val bash = MessageBlock.Tool("call-bash", "bash",
            Payload("""{"command":"coder tool ask_user_question"}""", false), false)
        val assistant = ChatMessage(2, "assistant", MessageContent(
            listOf(bash, MessageBlock.Text("after", false, false)),
            workByBlock = mapOf(1 to WorkSummary(start = 1))))
        val result = ChatMessage(3, "tool", MessageContent(results = mapOf("call-bash" to
            ToolResult(Payload("{}", false), failed = false, streaming = false, reasoning = ""))))
        val state = ConversationState("chat", listOf(assistant, result), emptyList(), false, 1)
        val merged = state.withNested(NestedRead(2, setOf("call-bash")), listOf(nestedCall()))
        assertEquals(setOf(2), merged.messages[0].content.workByBlock.keys)
        assertEquals("after", (merged.messages[0].content.blocks[2] as MessageBlock.Text).value)
    }

    @Test fun `the saved copy contains the bash row but not its nested call`() {
        val call = nestedCall()
        val merged = ConversationState.seed("chat", nestedPage()).withNested(
            NestedRead(call.messageId, setOf(call.bashId)), listOf(call))
        val copy = merged.encodeCopy(JSONObject().put("id", "chat"), 100_000)!!
        val saved = copy.getJSONArray("messages").toString()
        assertFalse(saved.contains(call.id))
        assertTrue(saved.contains("call-bash"))
    }
}
