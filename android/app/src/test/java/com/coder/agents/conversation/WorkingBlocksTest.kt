package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WorkingBlocksTest {
    private val prompt = message(1, text("Go"), role = "user")
    private val step = call("a").put("created_at", at(1))
    private val second = call("b").put("created_at", at(7))
    private val narration = text("On it.").put("narration", true)
    private val note = text("Next.")
    private val answer = text("Done.")
    private val thought = JSONObject("""{"type":"reasoning","text":"Checking"}""")
    private val source = JSONObject("""{"type":"source","url":"https://example.com/a"}""")
    private val hidden = call("s", "code_execution").put("provider_executed", true).put("created_at", at(3))
    private val found = result("s", 4).put("tool_name", "code_execution").put("provider_executed", true)

    private fun at(second: Int) = "1970-01-01T00:00:0${second}Z"
    private fun text(value: String) = JSONObject().put("type", "text").put("text", value)
    private fun call(id: String, name: String = "read_file") =
        JSONObject().put("type", "tool-call").put("tool_name", name).put("tool_call_id", id)
    private fun result(id: String, time: Int) = JSONObject().put("type", "tool-result").put("tool_call_id", id)
        .put("created_at", at(time)).put("result", JSONObject())
    private fun message(id: Long, vararg parts: JSONObject, role: String = "assistant") =
        ChatMessage(id, role, JSONArray(parts.toList()).content())
    private fun live(vararg parts: JSONObject) = parts.fold(MessageContent()) { content, part -> content.append(part, true) }
    private fun fold(vararg rows: ChatMessage, status: String = "waiting", stream: MessageContent = MessageContent(),
        kept: Set<String> = emptySet(), callout: Boolean = false) =
        Transcript(listOf(prompt) + rows, status, kept = kept, callout = callout).rows(stream, true).drop(1)

    private fun TranscriptRow.texts() = blocks.filterIsInstance<MessageBlock.Text>().map { it.value }
    private fun List<TranscriptRow>.layout() = map { if (it.steps) "steps:${it.stepCount}" else it.texts().joinToString("") }

    @Test fun `empty prompts separate answers and sources without adding a blank bubble`() {
        val history = listOf(message(2, answer, source), message(3, role = "user"),
            message(4, step), message(5, note, JSONObject().put("type", "source").put("url", "https://example.com/b")))
        val transcript = Transcript(history)
        for (collapse in listOf(false, true)) {
            val rows = transcript.rows(MessageContent(), collapse)
            val answers = rows.filterNot { it.steps }.filter { it.texts().isNotEmpty() }
            assertEquals(listOf("Done.", "Next."), answers.layout())
            assertEquals(listOf("https://example.com/a", "https://example.com/b"), answers.map { it.sources.single().url })
            assertFalse(rows.any { it.role == "user" })
        }
    }

    @Test fun `only the last turn stays active across empty prompts and earlier empty prompts still close work`() {
        val rows = fold(message(2, step), message(3, role = "user"), message(4, second),
            message(5, role = "user"), message(6, note), message(7, call("c")), status = "running")
        assertEquals(listOf("steps:1", "steps:1", "Next.", "steps:1"), rows.layout())
        assertEquals(listOf("work:1", "work:3", "6", "work:5"), rows.map { it.key })
    }

    @Test fun `hidden metadata and invisible provider responses do not close a pending answer`() {
        val page = JSONObject("""{"messages":[{"id":3,"role":"user","content":[{"type":"skill"},{"type":"context-file"}]}]}""")
        val metadata = ConversationState.seed("chat", page).messages.single()
        for (hiddenRow in listOf(metadata, message(3, hidden, found))) {
            val rows = fold(message(2, note), hiddenRow, message(4, step), message(5, answer))
            assertEquals(listOf("Next."), rows.first().texts())
            assertTrue(rows.first().steps)
            assertEquals(listOf("Done."), rows.last().texts())
        }
        val adjacent = listOf(message(2, step), message(4, second))
        fun plain(middle: ChatMessage) = Transcript(listOf(adjacent.first(), middle, adjacent.last())).rows(MessageContent(), false)
        assertEquals(1, plain(metadata).size)
        assertEquals(2, plain(message(3, role = "user")).size)
    }

    @Test fun `only visible tool calls affect steps grouping and copy`() {
        val empty = call("e", "execute").put("args", JSONObject().put("command", "   "))
        val output = result("e", 5).put("result", JSONObject().put("output", "discard"))
        val rows = listOf(message(2, step), message(3, empty), message(4, output, role = "tool"), message(5, second))
        val transcript = Transcript(rows, "waiting")
        val shown = transcript.rows(MessageContent(), false).single()
        assertEquals(listOf("a", "b"), shown.blocks.map { (it as MessageBlock.Tool).id })
        assertEquals(2, transcript.rows(MessageContent(), true).single().stepCount)
        val thinking = thought.put("created_at", at(6)).put("completed_at", at(8))
        val mixed = message(6, empty, thinking, second, answer, empty.put("tool_call_id", "extra"))
        val folded = fold(mixed)
        assertEquals(listOf("steps:1", "Done."), folded.layout())
        assertEquals(6000L, folded.first().work.start)
        assertEquals("Done.", folded.last().copyText)
        assertEquals("Done.", Transcript(listOf(mixed)).rows(MessageContent(), false).single().copyText)
    }

    @Test fun `a streamed child target or final result reveals a hidden pending call without changing history`() {
        val partial = call("c", "wait_agent")
        val running = Transcript(listOf(message(2, partial)), "running")
        val target = result("c", 2).apply { remove("result") }.put("result_delta", """{"chat_id":"other"}""")
        val final = result("c", 4)
        for (collapse in listOf(false, true)) {
            assertTrue(running.rows(MessageContent(), collapse).isEmpty())
            assertTrue(running.rows(live(result("c", 1).apply { remove("result") }.put("result_delta", "{")), collapse).isEmpty())
            for (part in listOf(target, final)) {
                val shown = running.rows(live(part), collapse).single()
                assertEquals("c", (shown.blocks.single() as MessageBlock.Tool).id)
                assertEquals(1, shown.stepCount)
            }
            assertTrue(running.rows(MessageContent(), collapse).isEmpty())
        }
        assertEquals(1, fold(message(2, partial)).single().stepCount)
    }

    @Test fun `only running targeted lifecycle actions need a child id and execute needs a command`() {
        val names = listOf("wait_agent", "message_agent", "close_agent", "interrupt_agent")
        val empty = names.map { call(it, it) } + call("empty", "execute").put("args", JSONObject().put("command", 3))
        val spawn = call("spawn", "spawn_agent")
        val command = call("exec", "execute").put("args_delta", """{"command":"test"""")
        val args = names.map { call(it, it).put("args", JSONObject().put("chat_id", "c")) }
        val transcript = Transcript(emptyList(), "running")
        for (collapse in listOf(false, true)) {
            assertTrue(transcript.rows(live(*empty.toTypedArray()), collapse).isEmpty())
            val initial = transcript.rows(live(*empty.toTypedArray(), spawn, command), collapse).single()
            assertEquals(2, initial.stepCount)
            assertEquals(listOf("spawn", "exec"), initial.blocks.map { (it as MessageBlock.Tool).id })
            val targets = transcript.rows(live(*args.toTypedArray()), collapse).single()
            assertEquals(names.size, targets.stepCount)
        }
    }

    @Test fun `folded narration retains stream ownership when idle precedes the stored reply`() {
        val prior = message(2, text("**Stored").put("narration", true), step)
        val pending = live(text("**Act").put("narration", true), text("ive").put("narration", true), second)
        val group = fold(prior, status = "waiting", stream = pending).single()
        assertTrue(group.steps && group.live)
        val text = group.blocks.filterIsInstance<MessageBlock.Text>()
        assertEquals(listOf("**Stored" to false, "**Active" to true), text.map { it.value to it.live })
    }

    @Test fun `live narration and interleaved answers sit between work until the turn ends`() {
        val content = arrayOf(narration, step, note, second, answer)
        val stream = fold(status = "running", stream = live(*content))
        val row = message(2, *content)
        val running = fold(row, status = "running")
        assertEquals(listOf("On it.", "steps:1", "Next.", "steps:1", "Done."), stream.layout())
        assertEquals(stream.layout(), running.layout())
        for (rows in listOf(stream, running)) assertEquals(5, rows.distinctBy { it.key }.size)
        assertEquals(stream.filter { it.steps }.map { it.key }, running.filter { it.steps }.map { it.key })
        assertTrue(stream.last().endsLive)
        assertFalse(stream.dropLast(1).any { it.endsLive })
        assertEquals(listOf(null, null, null, null, "On it.Next.Done."), running.map { it.copyText })
        val done = fold(row)
        assertEquals(listOf("steps:2", "Done."), done.layout())
        assertEquals(row.content.blocks.dropLast(1), done.first().blocks)
        assertEquals(running.last().key, done.last().key)
        assertEquals(running.last().copyText, done.last().copyText)
    }

    @Test fun `live work keeps its own item and disclosure when paging reveals another work block and its prompt`() {
        val recent = message(4, note)
        val history = listOf(prompt, message(2, step), message(3, result("a", 4), role = "tool"), recent)
        val stream = live(second, answer, call("c"))
        fun work(messages: List<ChatMessage>) = Transcript(messages, "running", hasMore = true, streamAfter = recent.id)
            .rows(stream, true).filter { it.steps }
        val initial = work(listOf(recent))
        val loaded = work(history)
        assertEquals(2, initial.size)
        assertEquals(3, loaded.size)
        assertEquals(3, loaded.distinctBy { it.key }.size)
        assertEquals(initial.map { it.key }, loaded.drop(1).map { it.key })
        for (row in initial) {
            val matching = loaded.filter { it.expansionKeys.any(row.expansionKeys::contains) }
            assertEquals(row.key, matching.single().key)
        }
    }

    @Test fun `earlier turns finish even while a later one works or parks`() {
        val history = arrayOf(message(2, step), message(3, note), message(4, second, answer),
            prompt.copy(id = 5), message(6, call("c"), note, call("d")), message(7, answer))
        for (status in listOf("running", "requires_action", "interrupting")) {
            val rows = fold(*history, status = status)
            assertEquals(listOf("steps:2", "Done.", "Go", "steps:1", "Next.", "steps:1", "Done."), rows.layout())
        }
    }

    @Test fun `completed thinking stays visible unless there are tools narration or reader interaction`() {
        val inspected = message(2, thought, step)
        val completed = fold(inspected, message(3, answer))
        assertEquals(listOf("steps:1", "Done."), completed.layout())
        assertEquals(inspected.content.blocks, completed.first().blocks)
        assertEquals(listOf("Checking", "Done."), fold(message(2, thought), message(3, answer)).layout())
        assertEquals(listOf("CheckingDone."), fold(message(2, thought, answer)).layout())
        assertEquals(listOf("steps:0", "Done."), fold(message(2, narration, answer)).layout())
        val start = fold(status = "running", stream = live(thought)).single()
        assertTrue(start.steps)
        assertTrue(start.endsLive)
        val output = live(thought, answer)
        assertEquals(listOf("CheckingDone."), fold(status = "running", stream = output).layout())
        val kept = fold(status = "running", stream = output, kept = setOf(start.key))
        assertEquals(listOf("steps:0", "Done."), kept.layout())
        assertFalse(kept.first().endsLive)
        assertEquals(start.expansionKeys, kept.first().expansionKeys)
        assertTrue(fold(status = "running").isEmpty())
    }

    @Test fun `prompt and action boundaries protect entire messages not just the last tool`() {
        val boundaries = listOf("ask_user_question", "propose_plan", "open_preview", "chat_summarized", "chat_cleared").map { call("q", it) } +
            JSONObject("""{"type":"hook-notice","text":"Notice"}""")
        for (boundary in boundaries) {
            val special = message(4, thought, call("other"), boundary)
            val rows = fold(message(2, step), message(3, note), special, message(5, second), message(6, answer))
            assertEquals(listOf(true, false, false, true, false), rows.map { it.steps })
            assertEquals(special.content.blocks, rows[2].blocks)
            assertEquals(listOf("Next."), rows[1].texts())
            assertEquals(5, rows.distinctBy { it.key }.size)
        }
    }

    @Test fun `an unresolved parked call stays outside work and callouts do not swallow streamed blocks`() {
        val waiting = message(2, narration, step)
        assertEquals(waiting.content.blocks, fold(waiting, status = "requires_action").single().blocks)
        val result = message(3, result("a", 4), role = "tool")
        assertEquals(listOf("On it.", "steps:1"), fold(waiting, result, status = "requires_action").layout())
        val parts = live(thought, second)
        for (rows in listOf(fold(status = "interrupting", stream = parts), fold(status = "running", stream = parts, callout = true))) {
            assertFalse(rows.single().steps)
            assertEquals(parts.blocks, rows.single().blocks)
        }
    }

    @Test fun `separate clocks stay with their own piece and include late results`() {
        val a = thought.put("created_at", at(0)).put("completed_at", at(1))
        val b = JSONObject(thought.toString()).put("created_at", at(6)).put("completed_at", at(7))
        val body = message(2, a, step, note, b, second)
        val results = message(3, result("a", 5), result("b", 9), role = "tool")
        val split = fold(body, results, status = "requires_action").filter { it.steps }
        assertEquals(listOf(0L, 6000L), split.map { it.work.start })
        assertEquals(listOf(5000L, 3000L), split.map { it.work.duration })
        assertEquals(9000L, fold(body, results).single().work.duration)
    }

    @Test fun `citation runs move ahead of their answer and count only without a provider`() {
        val also = JSONObject(source.toString()).put("url", "https://example.com/b")
        val cited = message(2, text("Do"), source, text("ne."), also)
        val rows = fold(cited)
        assertEquals(listOf("steps:1", "Done."), rows.layout())
        assertEquals(2, rows.last().sources.size)
        assertTrue(rows.first().sources.isEmpty())
        assertEquals("Done.", rows.last().copyText)
        assertEquals(2, fold(message(2, step), cited.copy(id = 3)).first().stepCount)
        val web = call("w", "web_search").put("provider_executed", true)
        assertEquals(1, fold(message(2, web), cited.copy(id = 3)).first().stepCount)
        assertEquals(1, fold(message(2, hidden, found), cited.copy(id = 3)).first().stepCount)
        val only = fold(message(2, source, also)).single()
        assertTrue(only.steps)
        assertEquals(1, only.stepCount)
        assertEquals(2, only.sources.size)
    }

    @Test fun `a hidden streaming search belongs with the citation and not the earlier tool`() {
        val parts = arrayOf(note, hidden, found, step, text("Next section"), second, answer, source)
        val rows = fold(status = "running", stream = live(*parts))
        assertEquals(listOf("Next.", "steps:1", "Next section", "steps:2", "Done."), rows.layout())
        assertEquals(listOf(0, 1), rows.filter { it.steps }.map { it.work.hiddenSteps })
        assertTrue(rows[3].blocks.contains(MessageBlock.Citations))
    }

    @Test fun `provider lead-in stays separate while live and folds before the final citation`() {
        val search = call("s", "web_search").put("provider_executed", true).put("created_at", at(3))
        val result = result("s", 4).put("tool_name", "web_search").put("provider_executed", true)
        val pieces = arrayOf(note, search, result, source, answer)
        val stream = fold(status = "running", stream = live(*pieces))
        val persisted = fold(message(2, *pieces), status = "running")
        for (rows in listOf(stream, persisted)) {
            assertEquals(listOf("Next.", "steps:1", "Done."), rows.layout())
            assertEquals(3000L, rows[1].work.start)
        }
        val done = fold(message(2, *pieces))
        assertEquals(listOf("steps:1", "Done."), done.layout())
        assertEquals(listOf("Next."), done.first().texts())
        assertEquals(persisted.last().key, done.last().key)
        assertEquals(1000L, done.first().work.duration)
    }

    @Test fun `interrupted detached results join the next step once or extend the previous one`() {
        val separate = message(3, hidden, found)
        val history = arrayOf(message(2, step, note), separate, message(4, second), message(5, answer))
        val rows = fold(*history, status = "running").filter { it.steps }
        assertEquals(listOf(1, 2), rows.map { it.stepCount })
        assertEquals(3000L, rows.last().work.start)
        val ended = fold(separate, message(4, note), message(5, second), message(6, answer))
        assertEquals(2, ended.first().stepCount)
        assertEquals(3000L, ended.first().work.start)
        assertEquals(3, ended.first().modelSteps)
        assertEquals(2, fold(message(2, step), separate).single().stepCount)
        assertEquals(listOf("Done."), fold(separate, message(4, answer)).layout())
    }

    @Test fun `provider without citations or visible tools never creates its own work row`() {
        for (parts in listOf(arrayOf(hidden, found, answer), arrayOf(hidden, found))) {
            val live = live(*parts)
            assertFalse(fold(status = "running", stream = live).any { it.steps })
            assertEquals(2, fold(message(2, step), status = "running", stream = live).first().stepCount)
            assertFalse(fold(message(2, *parts)).any { it.steps })
            val work = fold(message(2, step), message(3, *parts)).first()
            assertEquals(2, work.stepCount)
            assertEquals(2, work.modelSteps)
            assertEquals(3000L, work.work.duration)
        }
    }

    @Test fun `a cited search starts its own clock beside earlier stored work`() {
        val stream = live(note, hidden, found, text("Mid."), source)
        val rows = fold(message(2, step), status = "running", stream = stream)
        assertEquals(listOf("steps:1", "Next.", "steps:1", "Mid."), rows.layout())
        val work = rows.filter { it.steps }.map { it.work }
        assertEquals(listOf(1000L, 3000L), work.map { it.start })
        assertEquals(listOf(0, 1), work.map { it.hiddenSteps })
    }
}
