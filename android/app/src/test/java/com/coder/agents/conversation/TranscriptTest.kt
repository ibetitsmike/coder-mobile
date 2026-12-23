package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class TranscriptTest {
    @Test fun `durable results are matched by id without standalone rows or pending tools`() {
        val frames = ReplayFixtures.frames("turn-tools")
        var state = ConversationState.seed(JSONArray(frames.first()).getJSONObject(0).getString("chat_id"),
            ReplayFixtures.page("turn-tools"))
        frames.forEachIndexed { index, frame ->
            state = state.frame(frame)
            if (index == 6) {
                val tool = state.messages.last().content.blocks.filterIsInstance<MessageBlock.Tool>().single()
                assertTrue(Transcript(state.messages).pending(tool.id))
            }
        }
        val transcript = Transcript(state.messages)
        val rows = transcript.rows(state.live)
        assertFalse(rows.any { it.role == "tool" })
        val tools = rows.filter { it.steps }.flatMap { it.blocks }.filterIsInstance<MessageBlock.Tool>()
        assertEquals(3, tools.size)
        assertTrue(tools.all { it.id in transcript.results && !transcript.pending(it.id) })
        val edit = tools.last()
        val change = fileChanges(edit.name, edit.args.fields(), transcript.results[edit.id]?.value.fields(), false).single()
        assertTrue(change.additions > 0 && change.deletions > 0)
        assertEquals(rows.size, rows.distinctBy { it.key }.size)
        assertFalse(rows.last().steps)
    }

    @Test fun `durable message rows carry their id while merged and live rows stay anonymous`() {
        val user = ChatMessage(5, "user", TurnInput("prompt").content().content())
        val narration = ChatMessage(6, "assistant", MessageContent(listOf(MessageBlock.Text("work", false, true))))
        val read = ChatMessage(7, "assistant", MessageContent(listOf(
            MessageBlock.Tool("t", "read_file", Payload("""{"path":"a"}""", false), false))))
        val answer = ChatMessage(8, "assistant", MessageContent(listOf(MessageBlock.Text("Answer", false, false))))
        val transcript = Transcript(listOf(user, narration, read, answer))
        assertEquals(listOf(5L, null, 8L), transcript.rows(MessageContent()).map { it.messageId })
        val live = transcript.rows(MessageContent(listOf(MessageBlock.Text("live", false, false))))
        assertNull(live.last().messageId)
    }

    @Test fun `only the durable prompt projects an edit target`() {
        val prompt = TurnInput("Prompt").content().content()
        val transcript = Transcript(listOf(
            ChatMessage(5, "user", prompt, draft = ComposerDraft("Prompt")),
            ChatMessage(6, "assistant", TurnInput("Answer").content().content()),
            ChatMessage(firstPendingId, "user", prompt),
        ))
        val rows = transcript.rows(MessageContent())
        assertEquals(listOf(5L, null, null), rows.map { it.editableId })
        assertEquals(listOf(5L, 6L, null), rows.map { it.messageId })
    }

    @Test fun `live reasoning extends only the durable step tail and preserves the user row`() {
        val user = ChatMessage(1, "user", TurnInput("prompt").content().content())
        val tool = MessageBlock.Tool("t", "execute", Payload("""{"command":"test"}""", false), false)
        val transcript = Transcript(listOf(user, ChatMessage(2, "assistant", MessageContent(listOf(tool)))), status = ChatStatus.Running)
        val old = transcript.rows(MessageContent())
        val reasoning = MessageBlock.Text("work", true, false)
        val prose = MessageBlock.Text("answer", false, false)
        val rows = transcript.rows(MessageContent(listOf(reasoning, prose)))
        assertSame(old.first(), rows.first())
        assertEquals(listOf("1", "work:1", "live"), rows.map { it.key })
        assertTrue(rows[1].live)
        assertEquals(listOf(tool, reasoning), rows[1].blocks)
        assertEquals(listOf(prose), rows[2].blocks)
        assertEquals(listOf(tool), old.last().blocks)
        assertTrue(transcript.hasPending(MessageContent()))
    }

    @Test fun `incomplete streamed JSON recovers a partial command without guessing nested arrays`() {
        assertEquals("go test", Payload("""{"command":"go test""", true).fields()?.getString("command"))
        assertEquals("test", Payload("""{"name":"test","files":[{""", true).fields()?.getString("name"))
        assertNull(Payload("not JSON", true).fields())
        assertNull(Payload("""{"files":[{""", true).fields())
        assertNull(Payload("""{"command":"test""", false).fields())
    }

    @Test fun `rejected edits never present a diff as applied`() {
        val args = JSONObject("""{"files":[{"path":"file.go"}]}""")
        val result = JSONObject("""{"files":[{"path":"file.go","diff":"--- a/file.go\n+++ b/file.go\n-old\n+new"}]}""")
        val change = fileChanges("edit_files", args, result, false).single()
        assertEquals(1, change.additions)
        assertEquals(1, change.deletions)
        assertTrue(fileChanges("edit_files", args, result, true).single().lines.isEmpty())
    }

    @Test fun `tool queries accept encoded arrays and reject mixed types`() {
        val args = JSONObject("""{"queries":"[\"  foo \",\" \" ]","names":["bar",7]}""")
        assertEquals(listOf("foo"), args.stringList("queries"))
        assertNull(args.stringList("names"))
    }

    @Test fun `turn citations stay on the folded reads`() {
        val read = MessageBlock.Tool("a", "read_file", null, false)
        val source = SourceLink("https://example.com", "Example")
        val messages = listOf(
            ChatMessage(1, "assistant", MessageContent(listOf(read), sources = listOf(source))),
            ChatMessage(2, "assistant", MessageContent(listOf(read.copy(id = "b")))),
            ChatMessage(3, "assistant", MessageContent(listOf(read.copy(id = "c")))),
        )
        assertEquals(listOf(source), Transcript(messages).rows(MessageContent()).single().sources)
    }

    @Test fun `collapsed folding keeps grouped read steps with their ids and count`() {
        val reads = listOf("t1", "t2", "t3").map { MessageBlock.Tool(it, "read_file", null, false) }
        val transcript = Transcript(listOf(
            ChatMessage(1, "user", TurnInput("go").content().content()),
            ChatMessage(2, "assistant", MessageContent(listOf(reads[0]))),
            ChatMessage(3, "assistant", MessageContent(listOf(reads[1]))),
            ChatMessage(4, "assistant", MessageContent(listOf(reads[2])))))
        val rows = transcript.rows(MessageContent())
        assertEquals(listOf("1", "work:1"), rows.map { it.key })
        val tools = rows.last().blocks.filterIsInstance<MessageBlock.Tool>()
        assertEquals(listOf("t1", "t2", "t3"), tools.map { it.id })
        assertTrue(rows.last().steps)
    }

    @Test fun `groupedReads collapses only consecutive read_file calls within a row`() {
        val read = { id: String -> MessageBlock.Tool(id, "read_file", null, false) }
        val execute = MessageBlock.Tool("e", "execute", Payload("""{"command":"test"}""", false), false)
        val text = MessageBlock.Text("answer", false, false)
        val blocks = listOf(read("t1"), read("t2"), execute, text, read("t3"))
        val groups = blocks.groupedReads()
        assertEquals(listOf(2, 1, 1, 1), groups.map { it.size })
        assertEquals(blocks, groups.flatten())
        assertSame(blocks[0], groups[0][0])
        assertEquals(listOf(read("t1")), listOf(read("t1")).groupedReads().single())
        assertTrue(emptyList<MessageBlock>().groupedReads().isEmpty())
        val merged = Transcript(listOf(
            ChatMessage(1, "assistant", MessageContent(listOf(read("t1")))),
            ChatMessage(2, "assistant", MessageContent(listOf(read("t2"))))))
            .rows(MessageContent()).single().blocks
        assertEquals(listOf(read("t1"), read("t2")), merged.groupedReads().single())
    }
}
