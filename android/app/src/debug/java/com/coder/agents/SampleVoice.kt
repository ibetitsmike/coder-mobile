package com.coder.agents

import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalResources
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.*
import com.coder.agents.ui.*
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

private const val question = """{"questions":[{"header":"Fix","question":"Which fix should I keep?","options":[
    {"label":"Wait for the heartbeat flush"},{"label":"Retry the status check"},{"label":"Keep both"}]}]}"""

private class SampleHearing(private val screen: String) : Hearing {
    override suspend fun record(level: (Float) -> Unit, heard: (String) -> Unit) {
        if (screen == "32-voice-failures") throw MicException(MicFailure.Denied)
        if (screen == "32-voice-listening") heard("Now add a changelog entry for the fix")
        level(0.6f)
        awaitCancellation()
    }
}

private object SampleSpeech : Speech {
    override suspend fun speak(line: String): Boolean = awaitCancellation()
    override fun earcon() = Unit
}

private fun sampleView(status: ChatStatus, vararg blocks: MessageBlock) = ConversationView(history = ConversationState("c", listOf(
    ChatMessage(1, "user", MessageContent(listOf(MessageBlock.Text("Fix the flaky test", false, false)))),
    ChatMessage(2, "assistant", MessageContent(blocks.toList(), mapOf("q" to ToolResult(Payload("{}", false), false, false, ""))))),
    emptyList(), false, 1, status = status))

/** Voice mode in a fixed state, without a microphone and with speech that never ends. */
@Composable
internal fun SampleVoice(screen: String, close: () -> Unit) {
    val resources = LocalResources.current
    val view = remember { MutableStateFlow(sampleView(ChatStatus.Running)) }
    val mode = remember {
        VoiceMode(view, { _, _ -> false }, SampleHearing(screen), ResourceText(resources), VoiceSettings(pause = SendPause.Tap))
    }
    LaunchedEffect(mode) {
        launch { mode.run(SampleSpeech) }
        delay(100)
        when (screen) {
            "32-voice-listening" -> view.value = sampleView(ChatStatus.Waiting)
            "32-voice-speaking" -> view.value = sampleView(ChatStatus.Waiting, MessageBlock.Text(
                "Replaced the sleep with a trap on the heartbeat ticker, so the test waits for the flush.", false, false))
            "32-voice-question" -> {
                view.value = sampleView(ChatStatus.Waiting, MessageBlock.Tool("q", "ask_user_question", Payload(question, false), false))
                delay(600)
                mode.stopSpeaking()
            }
            "32-voice-failures" -> {
                view.value = sampleView(ChatStatus.Waiting, MessageBlock.Tool("q", "ask_user_question", Payload(question, false), false))
                delay(600)
                mode.choose(1)
            }
        }
    }
    val current by view.collectAsState()
    BoxWithConstraints(Modifier.fillMaxSize(), Alignment.BottomCenter) {
        if (maxWidth < railThreshold) VoiceModeScreen(mode, current, {}, close, close)
        else Column(Modifier.safeDrawingPadding()) { VoiceModePanel(mode, current, {}, close, close) }
    }
}
