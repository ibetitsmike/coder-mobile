package com.coder.agents.conversation

import com.coder.agents.chats.ChatStatus
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class VoiceModeTest {
    private class Mic : Hearing {
        var takes = 0
        var live = false
        var failure: MicFailure? = null
        private var words: (String) -> Unit = {}

        override suspend fun record(level: (Float) -> Unit, heard: (String) -> Unit) {
            takes++
            failure?.let { throw MicException(it) }
            live = true
            words = heard
            try {
                awaitCancellation()
            } finally {
                live = false
            }
        }

        fun say(text: String) = words(text)
    }

    private class Voice : Speech {
        val lines = mutableListOf<String>()
        var earcons = 0
        var available = true
        var current: CompletableDeferred<Boolean>? = null

        override suspend fun speak(line: String): Boolean {
            if (!available) return false
            lines += line
            return CompletableDeferred<Boolean>().also { current = it }.await()
        }

        override fun earcon() { earcons++ }
    }

    private val mic = Mic()
    private val speech = Voice()
    private val sent = mutableListOf<Pair<Submission, Boolean>>()
    private var accepts = true
    private val view = MutableStateFlow(ConversationView(history = history(ChatStatus.Waiting)))

    private fun text(value: String) = MessageBlock.Text(value, false, false)
    private fun history(status: ChatStatus, vararg blocks: MessageBlock, results: Map<String, ToolResult> = emptyMap()) = ConversationState("c", listOf(
        ChatMessage(1, "user", MessageContent(listOf(text("Hi")))), ChatMessage(2, "assistant", MessageContent(blocks.toList(), results))),
        emptyList(), false, 1, status = status)

    private fun submit(action: Submission, afterTurn: Boolean): Boolean {
        if (!accepts) return false
        sent += action to afterTurn
        view.update { it.copy(composer = it.composer.copy(pending = action, error = null)) }
        return true
    }

    private fun settle(failed: Boolean = false) = view.update {
        val action = checkNotNull(it.composer.pending)
        it.copy(composer = it.composer.copy(pending = null, error = if (failed) SubmissionError(action, null, null, false) else null))
    }

    private fun work() = view.update { it.copy(history = history(ChatStatus.Running)) }

    private fun answer(vararg blocks: MessageBlock, status: ChatStatus = ChatStatus.Waiting, results: Map<String, ToolResult> = emptyMap()) =
        view.update { it.copy(history = history(status, *blocks, results = results)) }

    private fun reconnecting(catchUpDone: Boolean = false) {
        view.update {
            it.copy(
                history = checkNotNull(it.history).copy(catchUpDone = catchUpDone),
                composer = it.composer.copy(connected = true),
            )
        }
    }

    private fun caughtUp() = reconnecting(catchUpDone = true)

    private fun TestScope.start(
        settings: VoiceSettings = VoiceSettings(),
        retryNestedCalls: () -> Unit = {},
    ): Pair<VoiceMode, Job> {
        val mode = VoiceMode(view, ::submit, mic, VoiceStrings, settings, retryNestedCalls)
        val job = backgroundScope.launch { mode.run(speech) }
        runCurrent()
        return mode to job
    }

    private fun TestScope.finishLine() {
        checkNotNull(speech.current).complete(true)
        runCurrent()
    }

    private fun TestScope.pass(millis: Long) {
        advanceTimeBy(millis)
        runCurrent()
    }

    private fun TestScope.ask(questions: String, result: String = "{}") {
        work()
        runCurrent()
        question(questions, result)
        pass(501)
    }

    private fun question(questions: String, result: String = "{}", id: String = "q") =
        answer(MessageBlock.Tool(id, "ask_user_question", Payload("""{"questions":$questions}""", false), false),
            results = mapOf(id to ToolResult(Payload(result, false), failed = false, streaming = false, reasoning = "")))

    private fun oldAsyncQuestion(questions: String) {
        question(questions, """{"questions":$questions,"async":true}""")
        view.update { current ->
            val state = checkNotNull(current.history)
            val later = ChatMessage(3, "user", MessageContent(listOf(text("Later"))))
            current.copy(history = state.copy(messages = state.messages + later))
        }
    }

    private fun nestedTurn(status: ChatStatus): ConversationState {
        val bash = MessageBlock.Tool("call-bash", "bash",
            Payload("""{"command":"coder tool ask_user_question"}""", false), false)
        val result = ToolResult(Payload("{}", false), failed = false, streaming = false, reasoning = "")
        return ConversationState("c", listOf(
            ChatMessage(1, "user", MessageContent(listOf(text("Hi")))),
            ChatMessage(2, "assistant", MessageContent(listOf(bash))),
            ChatMessage(3, "tool", MessageContent(results = mapOf("call-bash" to result)))),
            emptyList(), false, 1, status = status)
    }

    private fun withNestedQuestion(state: ConversationState, secret: Boolean = false): ConversationState {
        val read = state.nestedReads().single()
        val questions = if (secret)
            """{"questions":[{"question":"Token","secret":true,"options":[]}]}"""
        else """{"questions":[{"question":"Which database?","options":[{"label":"Postgres"}]}]}"""
        val call = NestedCall("00000000-0000-4000-8000-000000000001", 2, "call-bash", 1,
            "ask_user_question", true, Payload(questions, false), Payload(questions, false), false)
        return state.withNested(read, listOf(call))
    }

    private fun finishNested(state: ConversationState): ConversationState =
        state.withNested(state.nestedReads().single(), emptyList())

    private fun laterTurn(state: ConversationState) = state.copy(
        messages = state.messages + ChatMessage(4, "user", MessageContent(listOf(text("Later")))) +
            ChatMessage(5, "assistant", MessageContent(listOf(text("Done.")))),
        status = ChatStatus.Waiting)

    private val twoFixes = """[{"header":"Fix","question":"Which fix?","options":[{"label":"Wait"},{"label":"Retry"}]}]"""

    @Test fun `words send after a pause and a new recording starts empty`() = runTest {
        val (mode) = start()
        mic.say("Add a")
        pass(1000)
        mic.say("Add a changelog")
        pass(1499)
        assertEquals(emptyList<Any>(), sent)
        pass(2)
        assertEquals(listOf(Spoken("Add a changelog") to false), sent)
        assertEquals(VoicePhase.Sending, mode.state.phase)
        assertEquals("", mode.state.transcript)
        assertEquals(2, mic.takes)
        settle()
        runCurrent()
        assertEquals(VoicePhase.Listening, mode.state.phase)
        assertFalse(mode.state.sendFailed)
    }

    @Test fun `tap to send never sends by itself`() = runTest {
        val (mode) = start(VoiceSettings(pause = SendPause.Tap))
        mic.say("Hello")
        pass(60_000)
        assertEquals(0, sent.size)
        mode.send()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
    }

    @Test fun `words said during a send go out after it`() = runTest {
        start()
        mic.say("One")
        pass(1501)
        mic.say("Two")
        pass(5000)
        assertEquals(1, sent.size)
        settle()
        pass(1501)
        assertEquals(listOf<Submission>(Spoken("One"), Spoken("Two")), sent.map { it.first })
    }

    @Test fun `a message sent while the agent works waits for its turn`() = runTest {
        work()
        start()
        mic.say("Then stop")
        pass(1501)
        assertEquals(listOf(Spoken("Then stop") to true), sent)
    }

    @Test fun `a failed send can be sent again`() = runTest {
        val (mode) = start()
        accepts = false
        mic.say("Hello")
        pass(1501)
        assertTrue(mode.state.sendFailed)
        accepts = true
        mode.retry()
        runCurrent()
        settle(failed = true)
        runCurrent()
        assertTrue(mode.state.sendFailed)
        mode.retry()
        runCurrent()
        settle()
        runCurrent()
        assertFalse(mode.state.sendFailed)
        mode.retry()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello"), Spoken("Hello")), sent.map { it.first })
    }

    @Test fun `the answer is read with the microphone off`() = runTest {
        val (mode) = start()
        work()
        runCurrent()
        assertEquals(1, speech.earcons)
        assertTrue(mode.state.working)
        answer(text("Done.\n\nIt works."))
        pass(501)
        assertEquals(VoicePhase.Speaking, mode.state.phase)
        assertFalse(mic.live)
        assertEquals("Done.", mode.state.caption)
        finishLine()
        assertEquals("It works.", mode.state.caption)
        finishLine()
        assertEquals(listOf("Done.", "It works."), speech.lines)
        assertEquals(VoicePhase.Listening, mode.state.phase)
        assertTrue(mic.live)
        assertNull(mode.state.caption)
    }

    @Test fun `a failed turn says so`() = runTest {
        start()
        work()
        runCurrent()
        answer(status = ChatStatus.Error)
        pass(501)
        assertEquals(listOf("The turn failed. The chat shows why."), speech.lines)
    }

    @Test fun `the answer waits for nobody who already talks`() = runTest {
        val (mode) = start(VoiceSettings(pause = SendPause.Tap))
        work()
        runCurrent()
        mic.say("Wait, also")
        answer(text("Done."))
        pass(501)
        assertEquals(emptyList<String>(), speech.lines)
        assertEquals("Wait, also", mode.state.transcript)
    }

    @Test fun `stop speaking listens at once`() = runTest {
        val (mode) = start()
        work()
        runCurrent()
        answer(text("A long answer.\n\nMore."))
        pass(501)
        mode.stopSpeaking()
        runCurrent()
        assertEquals(listOf("A long answer."), speech.lines)
        assertTrue(mic.live)
        assertNull(mode.state.caption)
    }

    @Test fun `a speech engine that never answers does not hold voice mode`() = runTest {
        val (mode) = start()
        work()
        runCurrent()
        answer(text("Done."))
        pass(501)
        pass(12_000)
        assertEquals(VoicePhase.Listening, mode.state.phase)
        assertTrue(mic.live)
    }

    @Test fun `without an offline voice the answer stays on screen`() = runTest {
        val (mode) = start()
        speech.available = false
        work()
        runCurrent()
        answer(text("Done.\n\nIt works."))
        pass(501)
        assertTrue(mode.state.noVoice)
        assertEquals("Done.\nIt works.", mode.state.caption)
        assertTrue(mic.live)
        mic.say("Thanks")
        assertNull(mode.state.caption)
    }

    @Test fun `leaving stops the microphone and keeps the next answer silent`() = runTest {
        val (mode, job) = start()
        mic.say("Half a")
        work()
        runCurrent()
        job.cancel()
        runCurrent()
        mode.leave()
        assertFalse(mic.live)
        answer(text("Done."))
        backgroundScope.launch { mode.run(speech) }
        pass(501)
        assertTrue(mode.state.muted)
        assertEquals("", mode.state.transcript)
        assertEquals(emptyList<String>(), speech.lines)
        assertFalse(mic.live)
        mode.toggleMute()
        runCurrent()
        assertTrue(mic.live)
    }

    @Test fun `a call takes the microphone and the words still send`() = runTest {
        val (mode) = start()
        mic.say("Ship it")
        mode.interrupt()
        runCurrent()
        assertTrue(mode.state.muted)
        assertFalse(mic.live)
        pass(1501)
        assertEquals(listOf<Submission>(Spoken("Ship it")), sent.map { it.first })
    }

    @Test fun `a denied microphone mutes until the user tries again`() = runTest {
        mic.failure = MicFailure.Denied
        val (mode) = start()
        assertEquals(MicFailure.Denied, mode.state.micFailure)
        assertTrue(mode.state.muted)
        mic.failure = null
        mode.toggleMute()
        runCurrent()
        assertNull(mode.state.micFailure)
        assertTrue(mic.live)
    }

    @Test fun `an option heard is confirmed before it is sent`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        assertEquals("Which fix?", speech.lines.first())
        repeat(4) { finishLine() }
        assertEquals(listOf("Which fix?", "Option 1: Wait.", "Option 2: Retry.", "Say a number or a name."), speech.lines)
        mic.say("banana")
        pass(1501)
        assertEquals("I did not catch an option. Say its number or name.", speech.lines.last())
        finishLine()
        mic.say("the second one")
        pass(1501)
        assertEquals("You chose Retry. Say yes to send it, or tap it.", speech.lines.last())
        assertEquals(1, mode.state.question?.proposed)
        finishLine()
        mic.say("no")
        pass(1501)
        assertNull(mode.state.question?.proposed)
        finishLine()
        mic.say("two")
        pass(1501)
        finishLine()
        mic.say("yes")
        pass(1501)
        assertEquals(listOf<Submission>(ToolReply("q", "Retry")), sent.map { it.first })
        assertNull(mode.state.question)
    }

    @Test fun `an async question is read and its answer starts with the call line`() = runTest {
        val (mode) = start()
        ask(twoFixes, """{"questions":$twoFixes,"async":true}""")
        assertEquals("Which fix?", speech.lines.first())
        mode.choose(0)
        runCurrent()
        assertEquals(listOf<Submission>(ToolReply("q", "Answer to ask_user_question call q:\nWait")),
            sent.map { it.first })
    }

    @Test fun `a secret question is read with its note and takes no answer`() = runTest {
        question("""[{"question":"Token","secret":true,"options":[{"label":"Yes"}]}]""")
        val (mode) = start()
        assertNull(mode.state.question)
        assertEquals("Token", speech.lines.single())
        finishLine()
        assertEquals(listOf("Token", "This asks for a secret. Answer it in Coder on the web."), speech.lines)
        mode.stopSpeaking()
        runCurrent()
        mic.say("Yes")
        pass(1501)
        assertTrue(sent.isEmpty())
        assertEquals("This asks for a secret. Answer it in Coder on the web.", speech.lines.last())
        assertNull(mode.state.question)
    }

    @Test fun `an old async question is not read again`() = runTest {
        oldAsyncQuestion(twoFixes)
        val (mode) = start()
        runCurrent()
        assertNull(mode.state.question)
        assertTrue(speech.lines.isEmpty())
    }

    @Test fun `a question that already waits is read and answered`() = runTest {
        question(twoFixes)
        val (mode) = start()
        assertNotNull(mode.state.question)
        assertEquals("Which fix?", speech.lines.single())
        mode.stopSpeaking()
        runCurrent()
        mic.say("two")
        pass(1501)
        assertEquals(1, mode.state.question?.proposed)
        assertEquals(emptyList<Any>(), sent)
    }

    @Test fun `a question that loads after voice mode opens is read once`() = runTest {
        view.update { it.copy(history = null) }
        val (mode) = start()
        assertNull(mode.state.question)
        question(twoFixes)
        runCurrent()
        assertNotNull(mode.state.question)
        pass(1000)
        assertEquals(listOf("Which fix?"), speech.lines)
    }

    @Test fun `several questions are answered in turn by a tap or free words`() = runTest {
        val (mode) = start()
        ask("""[{"header":"Fix","question":"Which fix?","options":[{"label":"Wait"},{"label":"Retry"}]},{"header":"","question":"Any limit?","options":[]}]""")
        mode.choose(0)
        runCurrent()
        assertNotNull(mode.state.question)
        assertEquals("Any limit?", speech.lines.last())
        finishLine()
        assertEquals("Say your answer.", speech.lines.last())
        finishLine()
        mic.say("Ten minutes")
        pass(1501)
        assertEquals(listOf<Submission>(ToolReply("q", "1. Fix: Wait\n2. Question 2: Other: Ten minutes")), sent.map { it.first })
    }

    @Test fun `a tapped option replaces the words heard so far`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        mode.stopSpeaking()
        runCurrent()
        mic.say("two")
        val takes = mic.takes
        mode.choose(1)
        runCurrent()
        assertEquals(takes + 1, mic.takes)
        settle()
        pass(5000)
        assertEquals(listOf<Submission>(ToolReply("q", "Retry")), sent.map { it.first })
    }

    @Test fun `sending again stops the answer`() = runTest {
        val (mode) = start()
        accepts = false
        mic.say("Hello")
        pass(1501)
        accepts = true
        work()
        runCurrent()
        answer(text("Done."))
        pass(501)
        assertEquals(VoicePhase.Speaking, mode.state.phase)
        mode.retry()
        runCurrent()
        settle()
        runCurrent()
        assertEquals(VoicePhase.Listening, mode.state.phase)
        assertTrue(mic.live)
        assertNull(mode.state.caption)
    }

    @Test fun `voice mode waits for a question from an inner call`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Running)) }
        val (mode) = start()
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        runCurrent()
        pass(501)
        assertNull(mode.state.question)
        pass(2000)
        view.update { current ->
            current.copy(history = withNestedQuestion(checkNotNull(current.history)))
        }
        runCurrent()
        assertNotNull(mode.state.question)
        while (mode.state.phase == VoicePhase.Speaking) finishLine()
        assertEquals(1, speech.lines.count { it == "Which database?" })
    }

    @Test fun `voice mode reads the turn when an inner call read never finishes`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Running)) }
        start()
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        runCurrent()
        pass(501)
        pass(5000)
        assertEquals(listOf("Ran 1 step."), speech.lines)
        finishLine()
    }

    @Test fun `an old inner call read does not delay the next turn`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Running)) }
        start()
        view.update { current ->
            current.copy(history = laterTurn(checkNotNull(current.history)))
        }
        runCurrent()
        pass(501)
        assertEquals(listOf("Done."), speech.lines)
    }

    @Test fun `voice mode opens while an inner call read is open`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        val (mode) = start()
        pass(1000)
        view.update { current ->
            current.copy(history = withNestedQuestion(checkNotNull(current.history)))
        }
        runCurrent()
        assertNotNull(mode.state.question)
        while (mode.state.phase == VoicePhase.Speaking) finishLine()
        assertEquals(1, speech.lines.count { it == "Which database?" })
    }

    @Test fun `voice mode reads a question after history is replaced without a new turn`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        val (mode) = start()
        pass(1000)
        view.update { current ->
            val history = checkNotNull(current.history)
            val replaced = history.copy(messages = history.messages, promptRevision = history.promptRevision + 1)
            current.copy(history = withNestedQuestion(replaced))
        }
        runCurrent()
        assertNotNull(mode.state.question)
        while (mode.state.phase == VoicePhase.Speaking) finishLine()
        assertEquals(1, speech.lines.count { it == "Which database?" })
    }

    @Test fun `a new turn drops the question`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        assertNotNull(mode.state.question)
        work()
        runCurrent()
        assertNull(mode.state.question)
    }

    @Test fun `a step is read only on request and never over the user`() = runTest {
        val (quiet) = start()
        quiet.step("Running go test")
        runCurrent()
        assertEquals(0, speech.lines.size)
        val (mode) = start(VoiceSettings(steps = true))
        mic.say("Hold on")
        mode.step("Running go test")
        runCurrent()
        assertEquals(0, speech.lines.size)
        mode.send()
        runCurrent()
        settle()
        runCurrent()
        mode.step("Running go test")
        runCurrent()
        assertEquals(listOf("Running go test"), speech.lines)
    }

    @Test fun `an old secret question does not refuse ordinary words`() = runTest {
        oldAsyncQuestion("""[{"question":"Token","secret":true,"options":[{"label":"Yes"}]}]""")
        start()
        runCurrent()
        mic.say("Yes")
        pass(1501)
        assertEquals(listOf<Submission>(Spoken("Yes")), sent.map { it.first })
    }

    @Test fun `words wait for catch up and a secret question takes them`() = runTest {
        reconnecting()
        start()
        mic.say("Token")
        pass(1501)
        assertTrue(sent.isEmpty())
        question("""[{"question":"Token","secret":true,"options":[]}]""")
        caughtUp()
        runCurrent()
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(speech.lines.contains("This asks for a secret. Answer it in Coder on the web."))
    }

    @Test fun `words wait for catch up when a question is open and a secret replaces it`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        reconnecting()
        mic.say("Wait")
        pass(1501)
        assertTrue(sent.isEmpty())
        assertNotNull(mode.state.question)
        assertNull(mode.state.question?.proposed)
        question("""[{"question":"Token","secret":true,"options":[]}]""", id = "secret")
        caughtUp()
        runCurrent()
        finishLine()
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(speech.lines.contains("This asks for a secret. Answer it in Coder on the web."))
    }

    @Test fun `words take a replacement question after catch up`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        reconnecting()
        mic.say("Wait")
        pass(1501)
        assertTrue(sent.isEmpty())
        question("""[{"question":"Which branch?","options":[{"label":"main"},{"label":"feature"}]}]""", id = "other")
        caughtUp()
        runCurrent()
        assertTrue(sent.isEmpty())
        assertEquals("other", mode.state.question?.source?.id)
        assertEquals(emptyList<String>(), mode.state.question?.answers)
        assertNull(mode.state.question?.proposed)
        assertEquals(1, speech.lines.count { it == "Which branch?" })
        repeat(4) { finishLine() }
        mic.say("main")
        pass(1501)
        assertEquals(0, mode.state.question?.proposed)
        finishLine()
        mic.say("yes")
        pass(1501)
        assertEquals(listOf<Submission>(ToolReply("other", "main")), sent.map { it.first })
    }

    @Test fun `retry takes a replacement question after a catch up timeout`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        reconnecting()
        mic.say("Wait")
        pass(1501)
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(mode.state.sendFailed)
        assertTrue(mode.state.stillLoading)
        question("""[{"question":"Which branch?","options":[{"label":"main"},{"label":"feature"}]}]""", id = "other")
        caughtUp()
        runCurrent()
        mode.retry()
        runCurrent()
        assertTrue(sent.isEmpty())
        assertEquals("other", mode.state.question?.source?.id)
        assertEquals(1, speech.lines.count { it == "Which branch?" })
        while (mode.state.phase == VoicePhase.Speaking) finishLine()
    }

    @Test fun `retry answers an unchanged question after a catch up timeout`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        reconnecting()
        mic.say("Wait")
        pass(1501)
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(mode.state.sendFailed)
        assertTrue(mode.state.stillLoading)
        caughtUp()
        runCurrent()
        mode.retry()
        runCurrent()
        assertEquals(0, mode.state.question?.proposed)
        assertEquals("You chose Wait. Say yes to send it, or tap it.", speech.lines.last())
        assertTrue(sent.isEmpty())
    }

    @Test fun `words take a replacement question without a reconnect`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        question("""[{"question":"Which branch?","options":[{"label":"main"},{"label":"feature"}]}]""", id = "other")
        runCurrent()
        mic.say("Wait")
        pass(1501)
        assertTrue(sent.isEmpty())
        assertEquals("other", mode.state.question?.source?.id)
        assertNull(mode.state.question?.proposed)
        assertEquals(1, speech.lines.count { it == "Which branch?" })
        while (mode.state.phase == VoicePhase.Speaking) finishLine()
    }

    @Test fun `words can retry when the question closed during catch up`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        reconnecting()
        mic.say("Wait")
        pass(1501)
        assertTrue(sent.isEmpty())
        view.update { current ->
            val state = checkNotNull(current.history)
            val later = ChatMessage(3, "user", MessageContent(listOf(text("Later"))))
            current.copy(history = state.copy(messages = state.messages + later))
        }
        caughtUp()
        runCurrent()
        assertTrue(sent.isEmpty())
        assertNull(mode.state.question)
        assertTrue(mode.state.sendFailed)
        mode.retry()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Wait")), sent.map { it.first })
    }

    @Test fun `words answer an open question after catch up`() = runTest {
        val (mode) = start()
        ask(twoFixes)
        repeat(4) { finishLine() }
        reconnecting()
        mic.say("Wait")
        pass(1501)
        assertTrue(sent.isEmpty())
        assertNotNull(mode.state.question)
        assertNull(mode.state.question?.proposed)
        caughtUp()
        runCurrent()
        assertEquals(0, mode.state.question?.proposed)
        assertEquals("You chose Wait. Say yes to send it, or tap it.", speech.lines.last())
        assertTrue(sent.isEmpty())
    }

    @Test fun `words answer the second part of an unchanged question after catch up`() = runTest {
        val (mode) = start()
        ask("""[
            {"header":"First","question":"Which fix?","options":[{"label":"Wait"},{"label":"Retry"}]},
            {"header":"Second","question":"Which database?","options":[{"label":"Postgres"}]}
        ]""")
        repeat(4) { finishLine() }
        mic.say("Wait")
        pass(1501)
        finishLine()
        mic.say("yes")
        pass(1501)
        repeat(3) { finishLine() }
        assertEquals(listOf("Wait"), mode.state.question?.answers)
        reconnecting()
        mic.say("Postgres")
        pass(1501)
        caughtUp()
        runCurrent()
        assertTrue(sent.isEmpty())
        assertEquals(listOf("Wait"), mode.state.question?.answers)
        assertEquals("Which database?", mode.state.question?.current?.question)
        finishLine()
        mic.say("yes")
        pass(1501)
        assertEquals(listOf<Submission>(ToolReply("q", "1. First: Wait\n2. Second: Postgres")), sent.map { it.first })
    }

    @Test fun `words wait for catch up and then send once`() = runTest {
        reconnecting()
        start()
        mic.say("Hello")
        pass(1501)
        assertTrue(sent.isEmpty())
        answer(text("Done."))
        caughtUp()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
        pass(5000)
        assertEquals(1, sent.size)
    }

    @Test fun `words wait for catch up and retry after a timeout`() = runTest {
        reconnecting()
        val (mode) = start()
        mic.say("Hello")
        pass(1501)
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(mode.state.sendFailed)
        assertTrue(mode.state.stillLoading)
        caughtUp()
        runCurrent()
        mode.retry()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
        assertFalse(mode.state.stillLoading)
    }

    @Test fun `a dropped connection during catch up keeps words for retry`() = runTest {
        reconnecting()
        accepts = false
        val (mode) = start()
        mic.say("Hello")
        pass(1501)
        view.update { it.copy(composer = it.composer.copy(connected = false)) }
        runCurrent()
        assertTrue(sent.isEmpty())
        assertTrue(mode.state.sendFailed)
        assertFalse(mode.state.stillLoading)
        accepts = true
        caughtUp()
        runCurrent()
        mode.retry()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
    }

    @Test fun `voice mode opens before catch up reads a missed question once`() = runTest {
        reconnecting()
        question(twoFixes)
        val (mode) = start()
        runCurrent()
        assertNull(mode.state.question)
        assertTrue(speech.lines.isEmpty())
        caughtUp()
        runCurrent()
        assertNotNull(mode.state.question)
        while (mode.state.phase == VoicePhase.Speaking) finishLine()
        assertEquals(1, speech.lines.count { it == "Which fix?" })
    }

    @Test fun `words wait for history and a secret question takes them`() = runTest {
        view.update { it.copy(history = null) }
        val (mode) = start()
        mic.say("Token")
        pass(1501)
        assertTrue(sent.isEmpty())
        assertEquals("Token", mode.state.transcript)
        question("""[{"question":"Token","secret":true,"options":[]}]""")
        runCurrent()
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(speech.lines.contains("This asks for a secret. Answer it in Coder on the web."))
    }

    @Test fun `words wait for history and then send once`() = runTest {
        view.update { it.copy(history = null) }
        start()
        mic.say("Hello")
        pass(1501)
        assertTrue(sent.isEmpty())
        answer(text("Done."))
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
        pass(5000)
        assertEquals(1, sent.size)
    }

    @Test fun `words wait for an inner read and then send once`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        start()
        mic.say("Hello")
        pass(1501)
        assertTrue(sent.isEmpty())
        view.update { current -> current.copy(history = finishNested(checkNotNull(current.history))) }
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
        pass(5000)
        assertEquals(1, sent.size)
    }

    @Test fun `words added during the wait belong to one message`() = runTest {
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        start()
        mic.say("Hello")
        pass(1501)
        mic.say("Hello world")
        pass(100)
        assertTrue(sent.isEmpty())
        view.update { current -> current.copy(history = finishNested(checkNotNull(current.history))) }
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello world")), sent.map { it.first })
        pass(5000)
        assertEquals(1, sent.size)
    }

    @Test fun `words and retry request a nested read restart`() = runTest {
        var retries = 0
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        val (mode) = start(retryNestedCalls = { retries++ })
        mic.say("Hello")
        pass(1501)
        pass(5000)
        assertEquals(1, retries)
        assertTrue(mode.state.stillLoading)
        mode.retry()
        runCurrent()
        assertEquals(2, retries)
    }

    @Test fun `known history does not request a nested read restart`() = runTest {
        var retries = 0
        view.update { it.copy(history = finishNested(nestedTurn(ChatStatus.Waiting))) }
        start(retryNestedCalls = { retries++ })
        mic.say("Hello")
        pass(1501)
        assertEquals(0, retries)
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
    }

    @Test fun `an unfinished inner read keeps words for retry`() = runTest {
        val (mode) = start()
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        mic.say("Hello")
        pass(1501)
        pass(5000)
        assertTrue(sent.isEmpty())
        assertTrue(mode.state.stillLoading)
        view.update { current -> current.copy(history = finishNested(checkNotNull(current.history))) }
        runCurrent()
        mode.retry()
        runCurrent()
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
        assertFalse(mode.state.stillLoading)
    }

    @Test fun `retry refuses words when a secret question arrived`() = runTest {
        val (mode) = start()
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        mic.say("Token")
        pass(1501)
        pass(5000)
        assertTrue(sent.isEmpty())
        view.update { current ->
            current.copy(history = withNestedQuestion(checkNotNull(current.history), secret = true))
        }
        runCurrent()
        mode.retry()
        runCurrent()
        assertTrue(sent.isEmpty())
        assertFalse(mode.state.stillLoading)
        assertTrue(speech.lines.contains("This asks for a secret. Answer it in Coder on the web."))
    }

    @Test fun `retry checks a secret question that arrived after a failed send`() = runTest {
        accepts = false
        val (mode) = start()
        mic.say("Hello")
        pass(1501)
        runCurrent()
        assertTrue(mode.state.sendFailed)
        question("""[{"question":"Token","secret":true,"options":[]}]""")
        runCurrent()
        mode.retry()
        runCurrent()
        assertTrue(sent.isEmpty())
        assertFalse(mode.state.sendFailed)
        assertTrue(speech.lines.contains("This asks for a secret. Answer it in Coder on the web."))
    }

    @Test fun `an unavailable journal does not add a wait`() = runTest {
        view.update { current ->
            current.copy(history = nestedTurn(ChatStatus.Waiting).copy(nestedUnavailable = true))
        }
        start()
        mic.say("Hello")
        pass(1501)
        assertEquals(listOf<Submission>(Spoken("Hello")), sent.map { it.first })
        pass(5000)
        assertEquals(1, sent.size)
    }

    @Test fun `muting during the wait cancels the send`() = runTest {
        val (mode) = start()
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        mic.say("Hello")
        pass(1501)
        mode.toggleMute()
        runCurrent()
        pass(6000)
        assertTrue(sent.isEmpty())
        assertFalse(mode.state.stillLoading)
    }

    @Test fun `a recording restart during the wait cancels the send`() = runTest {
        val (mode) = start()
        view.update { it.copy(history = nestedTurn(ChatStatus.Waiting)) }
        mic.say("Hello")
        pass(1501)
        mode.interrupt()
        runCurrent()
        pass(6000)
        assertTrue(sent.isEmpty())
        assertFalse(mode.state.stillLoading)
    }
}
