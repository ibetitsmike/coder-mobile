package com.coder.agents.conversation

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
        val rows = transcript.rows(state.live, collapse = false)
        assertFalse(rows.any { it.role == "tool" })
        val tools = rows.flatMap { it.blocks }.filterIsInstance<MessageBlock.Tool>()
        assertEquals(3, tools.size)
        assertTrue(tools.all { it.id in transcript.results && !transcript.pending(it.id) })
        val edit = tools.last()
        val change = fileChanges(edit.name, edit.args.fields(), transcript.results[edit.id]?.value.fields(), false).single()
        assertTrue(change.additions > 0 && change.deletions > 0)
        val collapsed = transcript.rows(state.live, collapse = true)
        assertEquals(tools, collapsed.filter { it.steps }.flatMap { it.blocks }.filterIsInstance<MessageBlock.Tool>())
        assertEquals(collapsed.size, collapsed.distinctBy { it.key }.size)
        assertFalse(collapsed.last().steps)
    }

    @Test fun `durable message rows carry their id while merged and live rows stay anonymous`() {
        val user = ChatMessage(5, "user", TurnInput("prompt").content().content())
        val narration = ChatMessage(6, "assistant", MessageContent(listOf(MessageBlock.Text("work", false, true))))
        val read = ChatMessage(7, "assistant", MessageContent(listOf(
            MessageBlock.Tool("t", "read_file", Payload("""{"path":"a"}""", false), false))))
        val answer = ChatMessage(8, "assistant", MessageContent(listOf(MessageBlock.Text("Answer", false, false))))
        val transcript = Transcript(listOf(user, narration, read, answer))
        assertEquals(listOf(5L, 6L, null, 8L), transcript.rows(MessageContent(), collapse = false).map { it.messageId })
        assertEquals(listOf(5L, null, 8L), transcript.rows(MessageContent(), collapse = true).map { it.messageId })
        val live = transcript.rows(MessageContent(listOf(MessageBlock.Text("live", false, false))), collapse = false)
        assertNull(live.last().messageId)
    }

    @Test fun `only the durable prompt projects an edit target in both layouts`() {
        val prompt = TurnInput("Prompt").content().content()
        val transcript = Transcript(listOf(
            ChatMessage(5, "user", prompt, draft = ComposerDraft("Prompt")),
            ChatMessage(6, "assistant", TurnInput("Answer").content().content()),
            ChatMessage(firstPendingId, "user", prompt),
        ))
        for (collapse in listOf(false, true)) {
            val rows = transcript.rows(MessageContent(), collapse)
            assertEquals(listOf(5L, null, null), rows.map { it.editableId })
            assertEquals(listOf(5L, 6L, null), rows.map { it.messageId })
        }
    }

    @Test fun `live reasoning extends only the durable step tail and preserves the user row`() {
        val user = ChatMessage(1, "user", TurnInput("prompt").content().content())
        val tool = MessageBlock.Tool("t", "execute", Payload("""{"command":"test"}""", false), false)
        val transcript = Transcript(listOf(user, ChatMessage(2, "assistant", MessageContent(listOf(tool)))), status = "running")
        val old = transcript.rows(MessageContent(), true)
        val reasoning = MessageBlock.Text("work", true, false)
        val prose = MessageBlock.Text("answer", false, false)
        val rows = transcript.rows(MessageContent(listOf(reasoning, prose)), true)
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

    @Test fun `read only assistant runs merge into one row keyed through the newest member`() {
        val read1 = MessageBlock.Tool("t1", "read_file", null, false)
        val read2 = MessageBlock.Tool("t2", "read_file", null, false)
        val read3 = MessageBlock.Tool("t3", "read_file", null, false)
        val transcript = Transcript(listOf(
            ChatMessage(1, "assistant", MessageContent(listOf(read1))),
            ChatMessage(2, "tool", MessageContent(results = mapOf("t1" to ToolResult(null, false, false, "")))),
            ChatMessage(3, "assistant", MessageContent(listOf(read2))),
            ChatMessage(4, "user", TurnInput("next").content().content()),
            ChatMessage(5, "assistant", MessageContent(listOf(read3)))))
        val rows = transcript.rows(MessageContent(), false)
        assertEquals(listOf("read-file-group:through:3", "4", "read-file-group:through:5"), rows.map { it.key })
        assertEquals(listOf(read1, read2), rows.first().blocks)
    }

    @Test fun `rows with other blocks or non read tools stay plain rows and split runs`() {
        val read = MessageBlock.Tool("t1", "read_file", null, false)
        val execute = MessageBlock.Tool("t2", "execute", Payload("""{"command":"test"}""", false), false)
        val transcript = Transcript(listOf(
            ChatMessage(1, "assistant", MessageContent(listOf(read))),
            ChatMessage(2, "assistant", MessageContent(listOf(read.copy(id = "t3"), execute))),
            ChatMessage(3, "assistant", MessageContent(listOf(read.copy(id = "t4"),
                MessageBlock.Text("answer", false, false))))))
        val rows = transcript.rows(MessageContent(), false)
        assertEquals(listOf("read-file-group:through:1", "2", "3"), rows.map { it.key })
        assertEquals(listOf(read.copy(id = "t4"), MessageBlock.Text("answer", false, false)), rows.last().blocks)
    }

    @Test fun `explicit citations break a read run and turn citations stay on the final group`() {
        val read = MessageBlock.Tool("a", "read_file", null, false)
        val source = SourceLink("https://example.com", "Example")
        val messages = listOf(
            ChatMessage(1, "assistant", MessageContent(listOf(read), sources = listOf(source))),
            ChatMessage(2, "assistant", MessageContent(listOf(read.copy(id = "b")))),
            ChatMessage(3, "assistant", MessageContent(listOf(read.copy(id = "c")))),
        )
        val rows = Transcript(messages).rows(MessageContent(), false)
        assertEquals(listOf("1", "read-file-group:through:3"), rows.map { it.key })
        assertTrue(rows.first().sources.isEmpty())
        assertEquals(listOf(source), rows.last().sources)
        assertEquals(listOf(source), Transcript(messages).rows(MessageContent(), true).single().sources)
    }

    @Test fun `prepending older reads extends the run without changing its key`() {
        val read2 = MessageBlock.Tool("t2", "read_file", null, false)
        val before = Transcript(listOf(ChatMessage(2, "assistant", MessageContent(listOf(read2)))))
        assertEquals(listOf("read-file-group:through:2"), before.rows(MessageContent(), false).map { it.key })
        val after = Transcript(listOf(
            ChatMessage(1, "assistant", MessageContent(listOf(read2.copy(id = "t1")))),
            ChatMessage(2, "assistant", MessageContent(listOf(read2)))))
        val rows = after.rows(MessageContent(), false)
        assertEquals(listOf("read-file-group:through:2"), rows.map { it.key })
        assertEquals(listOf("t1", "t2"), rows.single().blocks.filterIsInstance<MessageBlock.Tool>().map { it.id })
    }

    @Test fun `collapsed folding keeps grouped read steps with their ids and count`() {
        val reads = listOf("t1", "t2", "t3").map { MessageBlock.Tool(it, "read_file", null, false) }
        val transcript = Transcript(listOf(
            ChatMessage(1, "user", TurnInput("go").content().content()),
            ChatMessage(2, "assistant", MessageContent(listOf(reads[0]))),
            ChatMessage(3, "assistant", MessageContent(listOf(reads[1]))),
            ChatMessage(4, "assistant", MessageContent(listOf(reads[2])))))
        val rows = transcript.rows(MessageContent(), true)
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
            .rows(MessageContent(), false).single().blocks
        assertEquals(listOf(read("t1"), read("t2")), merged.groupedReads().single())
    }
}
