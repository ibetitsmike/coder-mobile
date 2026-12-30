package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceTurnTest {
    private fun text(value: String, reasoning: Boolean = false) = MessageBlock.Text(value, reasoning, false)
    private fun tool(id: String, name: String, args: String = "{}") = MessageBlock.Tool(id, name, Payload(args, false), false)
    private fun done(failed: Boolean = false) = ToolResult(Payload("{}", false), failed, false, "")
    private fun user(id: Long) = ChatMessage(id, "user", MessageContent(listOf(text("Do it"))))
    private fun agent(id: Long, vararg blocks: MessageBlock) = ChatMessage(id, "assistant", MessageContent(blocks.toList()))
    private fun results(id: Long, vararg results: Pair<String, ToolResult>) = ChatMessage(id, "tool", MessageContent(results = results.toMap()))
    private fun history(vararg messages: ChatMessage) = ConversationState("c", messages.toList(), emptyList(), false, 1)

    @Test fun `the answer is the text after the last tool call and one line for the steps`() {
        val turn = history(
            user(1), agent(2, text("An older answer")), user(3),
            agent(4, text("Let me look."), tool("a", "execute")),
            results(5, "a" to done()),
            agent(6, tool("b", "edit_files", """{"files":[{"path":"a.go"},{"path":"b.go"}]}"""), tool("c", "write_file", """{"path":"a.go"}"""),
                tool("d", "write_file", """{"path":"broken.go"}""")),
            results(7, "b" to done(), "c" to done(), "d" to done(failed = true)),
            agent(8, text("Hidden thought", reasoning = true), text("Fixed the **flaky** test.\n\nIt waits now.")),
        ).voiceTurn(VoiceStrings)
        assertEquals(listOf("Fixed the flaky test.", "It waits now.", "Ran 4 steps, changed 2 files."), turn.lines)
        assertNull(turn.question)
    }

    @Test fun `a plan is announced and is not a step`() {
        val turn = history(user(1), agent(2, tool("p", "propose_plan")), results(3, "p" to done())).voiceTurn(VoiceStrings)
        assertEquals(listOf("The plan is ready. Tap Implement to approve it."), turn.lines)
    }

    @Test fun `an open question comes with the turn`() {
        val args = """{"questions":[{"header":"Fix","question":"Which one?","options":[{"label":"First"},{"label":"Last"}]}]}"""
        val turn = history(user(1), agent(2, text("I need to know."), tool("q", "ask_user_question", args)), results(3, "q" to done()))
            .voiceTurn(VoiceStrings)
        assertEquals("q", turn.question?.id)
        assertEquals(emptyList<String>(), turn.lines)
    }

    @Test fun `only a fresh async question is read and secret questions remain identifiable`() {
        val questions = """[{"question":"Proceed?","options":[{"label":"Yes"}]}]"""
        val args = """{"questions":$questions}"""
        val result = ToolResult(Payload("""{"questions":$questions,"async":true}""", false), false, false, "")
        val asked = agent(2, tool("q", "ask_user_question", args))
        val answered = results(3, "q" to result)
        val current = history(user(1), asked, answered)
        assertEquals("q", current.voiceTurn(VoiceStrings).question?.id)
        assertNull(history(user(1), asked, answered, user(4)).voiceTurn(VoiceStrings).question)

        val secretArgs = """{"questions":[{"question":"Token","secret":true}]}"""
        val secret = history(user(1), agent(2, tool("s", "ask_user_question", secretArgs)), results(3, "s" to done()))
            .voiceTurn(VoiceStrings)
        assertTrue(secret.question?.secret == true)
    }

    @Test fun `markdown reads as plain lines with placeholders`() {
        val lines = speechLines("""
            # Result

            See [the docs](https://example.com) and `go test`,
            then ![chart](x.png).

            - [x] First
            - Second

            > Quoted

            ```go
            a
            b
            ```

            | A | B |
            |---|---|
            | 1 | 2 |

            ---
        """.trimIndent(), VoiceStrings)
        assertEquals(listOf("Result", "See the docs and go test, then Image shown on screen .", "First", "Second", "Quoted",
            "Code block, 2 lines, shown on screen", "Table shown on screen"), lines)
    }

    @Test fun `the running step is the newest call without a result`() {
        val state = history(user(1), agent(2, tool("a", "execute"), tool("b", "execute")), results(3, "a" to done()))
        assertEquals("b", state.runningStep()?.id)
        assertNull(history(user(1), agent(2, tool("a", "execute")), results(3, "a" to done())).runningStep())
        assertNull(history(user(1), agent(2, tool("q", "ask_user_question"))).runningStep())
        assertEquals("live", state.copy(live = MessageContent(listOf(tool("live", "read_file")))).runningStep()?.id)
    }

    @Test fun `a command is named by its leading words`() {
        fun command(value: String) = tool("a", "execute", """{"command":"$value"}""").spokenCommand()
        assertEquals("go test", command("go test ./internal/server -count=1"))
        assertEquals("git commit", command("git commit -m x"))
        assertEquals("one two three", command("one two three four"))
        assertEquals("", command("FOO=1 make"))
    }
}
