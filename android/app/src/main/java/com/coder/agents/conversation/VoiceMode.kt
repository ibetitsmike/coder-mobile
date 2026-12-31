package com.coder.agents.conversation

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.chats.ChatStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

internal enum class MicFailure { Denied, Failed, NoLanguage }
internal class MicException(val failure: MicFailure) : Exception()

/** Speech to text on this device. */
internal interface Hearing {
    /** One recording. [heard] gets everything said so far. It runs until it is cancelled or fails with a [MicException]. */
    suspend fun record(level: (Float) -> Unit, heard: (String) -> Unit)
}

/** Text to speech on this device. */
internal interface Speech {
    /** Returns when [line] was read, false when nothing can read it. Cancelling stops it. */
    suspend fun speak(line: String): Boolean
    fun earcon()
}

internal enum class VoicePhase { Listening, Sending, Speaking }

internal data class VoiceQuestion(val source: PendingQuestion, val answers: List<String> = emptyList(), val proposed: Int? = null) {
    val current get() = source.questions[answers.size]
}

@Immutable
internal data class VoiceState(
    val phase: VoicePhase = VoicePhase.Listening,
    val transcript: String = "",
    val muted: Boolean = false,
    val working: Boolean = false,
    val question: VoiceQuestion? = null,
    val caption: String? = null,
    val sendFailed: Boolean = false,
    val stillLoading: Boolean = false,
    val micFailure: MicFailure? = null,
    val noVoice: Boolean = false,
) {
    val canSend get() = phase == VoicePhase.Listening && transcript.isNotBlank()
}

/** The agent works. Unlike [busy] this leaves out a turn that waits for an answer, which voice mode reads. */
private val ConversationView.agentWorks get() = working || history?.live?.blocks?.isNotEmpty() == true

/** The stream is open again, and the messages that it missed are not all here yet. */
private val ConversationView.catchesUp get() = composer.connected && history?.catchUpDone == false

/**
 * A spoken conversation with one chat: it hears the user, sends after a pause, reads the answer
 * aloud, and takes the answer to a question card (iOS VoiceModeMachine.swift and VoiceModeModel.swift).
 *
 * The microphone is off while it speaks. Android gives a speech recognizer no echo cancellation, so
 * it would hear the answer as the user's words. Every method runs on the main thread.
 */
internal class VoiceMode(
    private val view: StateFlow<ConversationView>,
    private val submit: (Submission, afterTurn: Boolean) -> Boolean,
    private val hearing: Hearing,
    private val text: VoiceText,
    val settings: VoiceSettings = VoiceSettings(),
    private val retryNestedCalls: () -> Unit = {},
) {
    var state by mutableStateOf(VoiceState(working = view.value.agentWorks))
        private set
    var level by mutableFloatStateOf(0f)
        private set
    val waitsForTap get() = settings.pause.millis == null
    val speaksSteps get() = settings.steps

    private var scope: CoroutineScope? = null
    private lateinit var speech: Speech
    private var recording: Job? = null
    private var pause: Job? = null
    private var checking = false
    private var reading: Job? = null
    private var lastSend: Submission? = null
    // The user left the app, so nothing reads aloud until they turn the mic on again.
    private var left = false

    suspend fun run(output: Speech) = try {
        coroutineScope {
            scope = this
            speech = output
            listen()
            if (!state.working && state.question == null) launch { readOpenQuestion() }
            view.map { it.agentWorks }.distinctUntilChanged().collectLatest(::follow)
        }
    } finally {
        scope = null
        level = 0f
        state = state.copy(phase = VoicePhase.Listening, caption = null, transcript = "")
    }

    private suspend fun follow(working: Boolean) {
        if (working == state.working) return
        state = state.copy(working = working, question = state.question.takeUnless { working })
        if (working) return speech.earcon()
        // The final message lands as the stream settles.
        delay(500)
        waitForNestedCalls()
        readTurn()
    }

    private suspend fun waitForNestedCalls() {
        withTimeoutOrNull(5_000) {
            view.first { it.history?.hasOpenNestedReadForLastTurn() != true }
        }
    }

    private suspend fun waitForCatchUp() {
        withTimeoutOrNull(5_000) { view.first { !it.catchesUp } }
    }

    /** A question that waited before voice mode opened has no end of a turn to announce it. */
    private suspend fun readOpenQuestion() {
        view.first { it.history != null }
        waitForCatchUp()
        val current = view.value
        if (current.agentWorks || current.composer.pending != null) return
        val turn = current.history?.messages?.lastOrNull { it.startsTurn }?.id
        waitForNestedCalls()
        val latest = view.value
        val latestTurn = latest.history?.messages?.lastOrNull { it.startsTurn }?.id
        if (latest.agentWorks || latest.composer.pending != null || latestTurn != turn ||
            state.question != null) return
        val asked = latest.history?.freshQuestion() ?: return
        val question = VoiceQuestion(asked)
        state = state.copy(question = question.takeUnless { it.source.secret })
        if (state.transcript.isBlank()) speak(read(question))
    }

    private fun readTurn() {
        val current = view.value
        val turn = current.history?.voiceTurn(text) ?: return
        val question = turn.question?.let(::VoiceQuestion)
        state = state.copy(question = question?.takeUnless { it.source.secret })
        // The user already says something else.
        if (state.transcript.isNotBlank()) return
        speak(turn.lines + listOfNotNull(text.text(R.string.voice_turn_failed).takeIf { current.status == ChatStatus.Error }) +
            question?.let(::read).orEmpty())
    }

    fun step(line: String) {
        if (speaksSteps && state.phase == VoicePhase.Listening && state.transcript.isBlank()) speak(listOf(line))
    }

    fun send() {
        if (state.canSend) commit()
    }

    fun retry() {
        val action = lastSend?.takeIf { state.phase != VoicePhase.Sending } ?: return
        stopSpeaking()
        lastSend = null
        state = state.copy(sendFailed = false, stillLoading = false)
        if (action is Spoken) {
            state = state.copy(transcript = action.text)
            commit()
        } else deliver(action)
    }

    fun stopSpeaking() {
        if (state.phase != VoicePhase.Speaking) return
        reading?.cancel()
        state = state.copy(phase = VoicePhase.Listening, caption = null)
        listen()
    }

    fun toggleMute() {
        left = false
        mute(!state.muted)
    }

    /** A call takes the microphone. What was heard still sends after the pause. */
    fun interrupt() {
        state = state.copy(muted = true)
        stopSpeaking()
        listen()
    }

    /** The user left the app or turned the screen off. */
    fun leave() {
        left = true
        mute(true)
        stopSpeaking()
    }

    fun choose(index: Int) {
        val question = state.question ?: return
        val option = question.current.options.getOrNull(index) ?: return
        if (state.phase == VoicePhase.Sending) return
        stopSpeaking()
        // The tap answers in place of what was heard so far.
        cancelPause()
        state = state.copy(transcript = "")
        answer(question, label(option, index))
        if (state.phase != VoicePhase.Speaking) listen()
    }

    private fun mute(muted: Boolean) {
        cancelPause()
        state = state.copy(muted = muted, transcript = "", micFailure = state.micFailure.takeIf { muted })
        listen()
    }

    /** Starts a new recording, so the next transcript starts empty, or ends the last one. */
    private fun listen() {
        if (checking) cancelPause()
        recording?.cancel()
        recording = null
        level = 0f
        if (state.muted || state.phase == VoicePhase.Speaking) return
        lateinit var job: Job
        job = scope?.launch(start = CoroutineStart.LAZY) {
            try {
                hearing.record(level = { if (recording === job) level = it }) { if (recording === job) heard(it) }
            } catch (e: MicException) {
                if (recording !== job) return@launch
                level = 0f
                state = state.copy(muted = true, micFailure = e.failure)
            }
        } ?: return
        recording = job
        job.start()
    }

    private fun heard(words: String) {
        val changed = words.trim() != state.transcript.trim()
        state = state.copy(transcript = words, caption = state.caption.takeIf { words.isBlank() })
        if (changed) awaitPause()
    }

    private fun cancelPause() {
        pause?.cancel()
        pause = null
        checking = false
    }

    private fun awaitPause() {
        if (checking) return
        cancelPause()
        val millis = settings.pause.millis ?: return
        if (state.transcript.isBlank()) return
        pause = scope?.launch {
            delay(millis)
            send()
        }
    }

    private fun commit() {
        if (checking) return
        val words = state.transcript.trim()
        if (words.isBlank()) {
            cancelPause()
            return
        }
        val question = state.question
        cancelPause()
        lastSend = null
        state = state.copy(caption = null, sendFailed = false, stillLoading = false)
        if (view.value.catchesUp || question == null && questionUnknown()) {
            checkQuestion(question)
            return
        }
        state = state.copy(transcript = "")
        decide(words)
    }

    private fun questionUnknown(): Boolean {
        val history = view.value.history ?: return true
        return view.value.catchesUp || history.hasOpenNestedReadForLastTurn()
    }

    private fun decide(words: String) {
        val question = state.question
        // A secret question cannot be answered by an ordinary spoken message.
        val secret = view.value.history?.freshQuestion()?.secret == true
        if (secret) speak(listOf(text.text(R.string.question_secret)))
        else if (question != null) reply(question, words)
        else deliver(Spoken(words))
        // Reading aloud turned the recording off already.
        if (state.phase != VoicePhase.Speaking) listen()
    }

    private fun checkQuestion(asked: VoiceQuestion?) {
        val currentScope = scope
        if (currentScope == null) {
            checking = false
            return
        }
        retryNestedCalls()
        checking = true
        lateinit var job: Job
        job = currentScope.launch(start = CoroutineStart.LAZY) {
            try {
                view.first { it.history != null }
                waitForCatchUp()
                waitForNestedCalls()
                if (!isActive || !checking || pause !== job) return@launch
                val current = view.value
                val unknown = current.history == null || current.catchesUp || current.history.hasOpenNestedReadForLastTurn()
                val words = state.transcript.trim()
                if (words.isBlank()) return@launch
                checking = false
                pause = null
                if (unknown) {
                    lastSend = Spoken(words)
                    state = state.copy(transcript = "", caption = null, sendFailed = true,
                        stillLoading = true, phase = VoicePhase.Listening)
                    listen()
                } else {
                    val open = current.history?.freshQuestion()
                    if (asked != null && open?.id != asked.source.id) questionChanged(open, words)
                    else {
                        state = state.copy(transcript = "")
                        decide(words)
                    }
                }
            } finally {
                if (pause === job) {
                    pause = null
                    checking = false
                }
            }
        }
        pause = job
        job.start()
    }

    /** The words answered a question that is not open any more. */
    private fun questionChanged(open: PendingQuestion?, words: String) {
        if (open != null && state.question?.source?.id == open.id) {
            state = state.copy(transcript = "")
            listen()
            return
        }
        val question = open?.let(::VoiceQuestion)
        state = state.copy(transcript = "", question = question?.takeUnless { it.source.secret })
        if (question != null) return speak(read(question))
        // Without a question they can be a message of their own, but only the user knows that.
        lastSend = Spoken(words)
        state = state.copy(sendFailed = true, phase = VoicePhase.Listening)
        listen()
    }

    private fun deliver(action: Submission) {
        lastSend = action
        state = state.copy(phase = VoicePhase.Sending, sendFailed = false, stillLoading = false)
        scope?.launch {
            val sent = submit(action, view.value.busy) &&
                view.first { it.composer.pending !== action }.composer.error?.action !== action
            // A newer message replaced this one.
            if (lastSend !== action) return@launch
            if (sent) lastSend = null
            state = state.copy(sendFailed = !sent, stillLoading = false,
                phase = if (state.phase == VoicePhase.Sending) VoicePhase.Listening else state.phase)
            awaitPause()
        }
    }

    private fun speak(lines: List<String>) {
        if (lines.isEmpty() || left) return
        reading?.cancel()
        state = state.copy(phase = VoicePhase.Speaking)
        listen()
        reading = scope?.launch {
            var read = true
            for (line in lines) {
                state = state.copy(caption = line)
                // A speech engine that never answers must not hold voice mode here.
                read = withTimeoutOrNull(10_000L + 200L * line.length) { speech.speak(line) } ?: true
                if (!read) break
            }
            // The answer stays on screen when nothing reads it.
            state = state.copy(phase = VoicePhase.Listening, noVoice = !read, caption = if (read) null else lines.joinToString("\n"))
            listen()
        }
    }

    private fun reply(question: VoiceQuestion, words: String) {
        val options = question.current.options
        // "Other" is the only way to answer a question without options.
        if (options.isEmpty()) return answer(question, text.text(R.string.question_other_answer, words))
        val match = matchSpokenOption(words, options.map { it.label })
        val proposed = question.proposed
        if (proposed != null && (match == null || match == proposed) && isSpokenYes(words)) {
            return answer(question, label(options[proposed], proposed))
        }
        if (proposed != null && match == null && isSpokenNo(words)) {
            state = state.copy(question = question.copy(proposed = null))
            return speak(listOf(text.text(R.string.voice_question_again)))
        }
        if (match == null) return speak(listOf(text.text(R.string.voice_question_no_match)))
        state = state.copy(question = question.copy(proposed = match))
        speak(listOf(text.text(R.string.voice_question_confirm, label(options[match], match))))
    }

    private fun answer(question: VoiceQuestion, answer: String) {
        val next = question.copy(answers = question.answers + answer, proposed = null)
        val questions = next.source.questions
        if (next.answers.size < questions.size) {
            state = state.copy(question = next)
            return speak(read(next))
        }
        state = state.copy(question = null)
        val headers = questions.mapIndexed { i, asked -> asked.header.ifEmpty { text.text(R.string.question_number, i + 1) } }
        deliver(next.source.reply(formatAnswers(headers, next.answers)))
    }

    private fun label(option: AnswerOption, index: Int) = option.label.ifEmpty { text.text(R.string.question_option, index + 1) }

    private fun read(question: VoiceQuestion): List<String> {
        val current = question.current
        val asked = current.question.ifEmpty { text.text(R.string.question_missing) }
        if (question.source.secret) return listOf(asked, text.text(R.string.question_secret))
        if (current.options.isEmpty()) return listOf(asked, text.text(R.string.voice_question_open))
        return listOf(asked) + current.options.mapIndexed { i, option ->
            text.text(R.string.voice_question_option, i + 1, label(option, i))
        } + text.text(R.string.voice_question_prompt)
    }
}
