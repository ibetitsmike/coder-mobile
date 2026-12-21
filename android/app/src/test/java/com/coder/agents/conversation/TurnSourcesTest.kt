package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class TurnSourcesTest {
    private val url = "https://example.com/docs?q=x"
    private val link = SourceLink(url, "Docs")
    private val call = JSONObject("""{"type":"tool-call","tool_call_id":"s","tool_name":"web_search","provider_executed":true}""")
    private fun page(id: String) = JSONObject("""{"type":"source","url":"$url","title":"Docs","tool_call_id":"$id"}""")
    private val answer = MessageBlock.Text("Answer", false, false)

    @Test fun `only matching earlier calls receive unique pages in live and durable content`() {
        val delta = JSONObject("""{"type":"tool-call","tool_call_id":"s","args_delta":"{}"}""")
        val parts = listOf(page("s"), call, page("s"), page("s"), delta, page("unknown"), JSONObject("""{"type":"source"}"""))
        val streamed = parts.fold(MessageContent()) { body, part -> body.append(part, true) }
        val durable = JSONArray(parts).content()
        for (body in listOf(streamed, durable)) {
            val tool = body.blocks.filterIsInstance<MessageBlock.Tool>().single()
            assertTrue(tool.providerExecuted)
            assertEquals(listOf(link), tool.pages)
            assertEquals(listOf(link), body.sources)
        }
    }

    @Test fun `sources between text deltas do not split the text or create extra tool results`() {
        val text = JSONObject("""{"type":"text","text":"Line"}""")
        val live = MessageContent().append(text, true).append(page("other"), true).append(text, true)
        assertEquals(listOf(MessageBlock.Text("LineLine", false, false, live = true), MessageBlock.Citations), live.blocks)
        assertEquals(listOf(link), live.sources)
        assertTrue(live.results.isEmpty())
    }

    private fun message(id: Long, block: MessageBlock, vararg refs: SourceLink, role: String = "assistant") =
        ChatMessage(id, role, MessageContent(listOf(block), sources = refs.toList()))

    @Test fun `deduplicate across a turn preferring the first descriptive title and defer only the active turn`() {
        val second = SourceLink("https://example.com/other", "More")
        val history = listOf(
            message(1, answer, SourceLink(url, url), second),
            message(2, answer, link),
            message(3, answer, SourceLink(url, "New title")),
            message(4, answer, role = "user"),
            message(5, answer, link),
        )
        fun links(active: Boolean) = Transcript(history, status = if (active) "running" else "waiting").rows(MessageContent(), false).map { it.sources }
        assertEquals(listOf(emptyList(), emptyList(), listOf(link, second), emptyList(), emptyList()), links(true))
        assertEquals(listOf(link), links(false).last())
    }

    @Test fun `compaction after an answer reveals citations but does not host them`() {
        val history = listOf(message(1, answer, link))
        val summary = MessageBlock.Tool("c", "chat_summarized", null, false)
        val transcript = Transcript(history + message(2, summary), status = "running")
        assertEquals(listOf(listOf(link), emptyList()), transcript.rows(MessageContent(), true).map { it.sources })
        assertEquals(listOf(link), Transcript(history, status = "running", compacting = true).rows(MessageContent(), false).single().sources)
        val work = message(1, answer.copy(narration = true), link)
        assertTrue(Transcript(listOf(work), status = "running", compacting = true).rows(MessageContent(), true).single().sources.isEmpty())
        assertEquals(listOf(link), Transcript(listOf(work)).rows(MessageContent(), true).single().sources)
    }

    @Test fun `a source-only tail can host a pill but hidden metadata cannot`() {
        val citation = ChatMessage(2, "assistant", JSONArray().put(page("unknown")).content())
        val history = listOf(message(1, answer), citation, ChatMessage(3, "assistant", MessageContent()))
        val plain = Transcript(history).rows(MessageContent(), false)
        assertEquals(listOf("1", "2"), plain.map { it.key })
        assertEquals(listOf(link), plain.last().sources)
        val folded = Transcript(history).rows(MessageContent(), true).single()
        assertEquals(1, folded.stepCount)
        assertEquals(listOf(link), folded.sources)
        val running = Transcript(history, status = "running")
        assertEquals("1", running.rows(MessageContent(), false).single().key)
        assertTrue(running.rows(MessageContent(), true).all { it.sources.isEmpty() })
    }

    @Test fun `folded attachment-only rows are not citation hosts`() {
        val history = listOf(message(1, answer, link), message(2, MessageBlock.Reference("file", "example.txt")))
        val transcript = Transcript(history)
        assertEquals(listOf(link), transcript.rows(MessageContent(), false).last().sources)
        assertEquals(listOf(link), transcript.rows(MessageContent(), true).first().sources)
    }

    @Test fun `agent files and sources share one host when the turn ends`() {
        val photo = ChatAttachment("photo.jpg", "image/jpeg", "pic")
        val notes = ChatAttachment("notes.txt", "text/plain", "notes")
        fun file(item: ChatAttachment) = MessageBlock.Reference("file", item.name!!, item)
        val history = listOf(message(1, file(notes), role = "user"), message(2, file(photo)),
            message(3, answer, link), message(4, file(notes)))
        fun rows(active: Boolean, collapse: Boolean) = Transcript(history, status = if (active) "running" else "waiting").rows(MessageContent(), collapse)
        for (collapse in listOf(true, false)) {
            assertTrue(rows(true, collapse).all { it.attachments.isEmpty() })
            val rows = rows(false, collapse)
            assertEquals(listOf(link), rows.last().sources)
            assertEquals(listOf(photo, notes), rows.last().attachments)
            assertEquals(if (collapse) listOf("1", "3") else listOf("1", "2", "3", "4"), rows.map { it.key })
            assertEquals(listOf(file(notes)), rows.first().blocks)
        }
    }

    @Test fun `folded files from mixed rows stay accessible on a steps host or without an answer`() {
        val photo = ChatAttachment(null, "image/jpeg", "pic")
        val file = MessageBlock.Reference("file", "file", photo)
        val tool = MessageBlock.Tool("id", "read_file", null, false)
        val work = ChatMessage(1, "assistant", MessageContent(listOf(tool, file)))
        val rows = Transcript(listOf(work, message(2, answer, role = "user"), message(3, file))).rows(MessageContent(), true)
        assertTrue(rows.first().steps)
        assertEquals(listOf(tool, file), rows.first().blocks)
        assertEquals(1, rows.first().stepCount)
        assertEquals(listOf(photo), rows.first().attachments)
        assertEquals(listOf(photo), rows.last().attachments)
    }

    @Test fun `the file stays inside its work disclosure and the completed answer owns the pill`() {
        val attachment = ChatAttachment("result.csv", "text/csv", "report")
        val file = MessageBlock.Reference("file", "result.csv", attachment)
        val tool = MessageBlock.Tool("id", "read_file", null, false)
        val work = ChatMessage(1, "assistant", MessageContent(listOf(tool, file)))
        for (collapse in listOf(false, true)) {
            val rows = Transcript(listOf(work, message(2, answer))).rows(MessageContent(), collapse)
            assertEquals(2, rows.size)
            assertEquals(collapse, rows.first().steps)
            assertEquals(listOf(tool, file), rows.first().blocks)
            assertTrue(rows.first().attachments.isEmpty())
            assertEquals(listOf(attachment), rows.last().attachments)
        }
    }

    @Test fun `starts turn follows the pinned visibility boundary on raw user content`() {
        val page = JSONObject("""{"messages":[
            {"id":1,"role":"user","content":[{"type":"text","text":"go"}]},
            {"id":2,"role":"assistant","content":[{"type":"text","text":"answer"}]},
            {"id":3,"role":"user","content":[{"type":"context-file"}]},
            {"id":4,"role":"user","content":[{"type":"skill"}]},
            {"id":5,"role":"user","content":[{"type":"tool-result","tool_call_id":"p","provider_executed":true}]},
            {"id":6,"role":"user","content":[{"type":"tool-result","tool_call_id":"p"}]},
            {"id":7,"role":"user","content":[{"type":"context-file"},{"type":"text","text":"go"}]},
            {"id":8,"role":"user","content":[{"type":"hook-context"}]},
            {"id":9,"role":"user","content":[{"type":"text","text":"  "}]},
            {"id":10,"role":"user"},
            {"id":11,"role":"user","content":[]},
            {"id":12,"role":"user","content":[{"type":"tool-result","provider_executed":"true"}]},
            {"id":13,"role":"user","content":[{"type":"tool-result","provider_executed":true},{"type":"skill"}]}
        ]}""")
        val state = ConversationState.seed("c", page)
        assertEquals(listOf(1L, 6L, 7L, 8L, 9L, 10L, 11L, 12L, 13L), state.messages.filter { it.startsTurn }.map { it.id })
        val pending = state.copy(pending = state.pending.send(TurnInput("queued"), false, false, state.queue))
        assertTrue(pending.shownMessages.last().startsTurn)
    }

    @Test fun `show host and path for untitled pages and never launch provider schemes or credentials`() {
        assertEquals("example.com/docs", SourceLink(url, "").label)
        assertEquals("Docs", link.label)
        assertEquals(url, link.href.toString())
        for (value in listOf("data:text/plain,hi", "file:///private", "intent://example", "bad", "https://name@example.com")) {
            val page = SourceLink(value, "Readable")
            assertEquals("Readable", page.label)
            assertNull(page.href)
        }
    }
}
