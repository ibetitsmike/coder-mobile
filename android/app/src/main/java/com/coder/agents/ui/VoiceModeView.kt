package com.coder.agents.ui

import android.Manifest
import android.content.Context
import android.speech.SpeechRecognizer
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme

internal fun Context.offersVoice() = SpeechRecognizer.isOnDeviceRecognitionAvailable(this)

/** Voice settings belong to the device, as on iOS, and not to one account. */
internal fun Context.voicePreferences() = getSharedPreferences("voice", Context.MODE_PRIVATE)

/** The chat's voice mode while it is open, and the way to open it. */
internal class VoiceHost(val mode: VoiceMode?, val open: (() -> Unit)?, val close: () -> Unit)

@Composable
internal fun rememberVoiceHost(feed: ConversationFeed): VoiceHost {
    val context = LocalContext.current
    val slot = retain(feed) { mutableStateOf<VoiceMode?>(null) }
    // A refusal opens it too. It then says why the microphone is off.
    val permission = rememberLauncherForActivityResult(RequestPermission()) {
        val app = context.applicationContext
        slot.value = VoiceMode(feed.view, feed::trySubmit, DeviceHearing(app), ResourceText(app.resources),
            VoiceSettings.load(app.voicePreferences()), feed::retryNestedCalls)
    }
    val offered = remember(context) { context.offersVoice() }
    val mode = slot.value
    if (mode != null) RunVoice(mode, feed)
    return VoiceHost(mode, if (offered) ({ permission.launch(Manifest.permission.RECORD_AUDIO) }) else null) { slot.value = null }
}

@Composable
private fun RunVoice(mode: VoiceMode, feed: ConversationFeed) {
    val context = LocalContext.current
    val activity = LocalActivity.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(mode, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            try {
                context.runVoice(mode)
            } finally {
                // A rotation is not leaving.
                if (activity?.isChangingConfigurations != true) mode.leave()
            }
        }
    }
    if (mode.speaksSteps) SpokenSteps(mode, feed.view.collectAsState().value)
}

@Composable
private fun SpokenSteps(mode: VoiceMode, view: ConversationView) {
    val tool = view.history?.takeIf { view.working }?.runningStep() ?: return
    val line = spokenStep(tool)
    LaunchedEffect(tool.id, line.isEmpty()) {
        if (line.isNotEmpty()) mode.step(line)
    }
}

@Composable
private fun spokenStep(tool: MessageBlock.Tool): String {
    // Arguments that still arrive do not parse yet.
    val args = remember(tool.args) { tool.args.fields() } ?: return ""
    if (tool.name == "bash") {
        val description = tool.spokenDescription() ?: return ""
        if (description.isNotEmpty() && tool.isShellCall(running = true)) return description
    }
    if (tool.isShellCall(running = true)) {
        return tool.spokenCommand().let { if (it.isEmpty()) "" else stringResource(R.string.voice_step_running, it) }
    }
    val files = tool.changedPaths().ifEmpty { listOf(args.string("path")).filter { tool.name == "read_file" && it.isNotEmpty() } }
    if (files.isNotEmpty()) {
        val file = if (files.size == 1) files.first().substringAfterLast('/') else stringResource(R.string.receipt_files, files.size)
        return receiptFileLabel(tool.name, file, running = true, failed = false)
    }
    return toolLabel(tool, args, null, running = true, failed = false, receipt = true)
}

/** Voice mode over the whole screen. */
@Composable
internal fun VoiceModeDialog(mode: VoiceMode, view: ConversationView, stop: () -> Unit, close: () -> Unit, keyboard: () -> Unit) {
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Surface(Modifier.fillMaxSize(), color = CoderTheme.colors.surfacePrimary) {
            VoiceModeScreen(mode, view, stop, close, keyboard)
        }
    }
}

@Composable
internal fun VoiceModeScreen(mode: VoiceMode, view: ConversationView, stop: () -> Unit, close: () -> Unit, keyboard: () -> Unit) {
    val title = stringResource(R.string.voice_mode)
    KeepScreenOn(!mode.state.muted)
    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 16.dp, vertical = 12.dp).semantics { paneTitle = title },
        horizontalAlignment = Alignment.CenterHorizontally) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            RoundButton(R.drawable.ic_queue_remove, stringResource(R.string.voice_mode_close), onClick = close)
            Text(title, Modifier.weight(1f).semantics { heading() }, style = CoderTheme.type.barTitle, textAlign = TextAlign.Center)
            RoundButton(R.drawable.ic_keyboard, stringResource(R.string.voice_mode_keyboard), onClick = keyboard)
        }
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(vertical = 16.dp),
                Arrangement.spacedBy(24.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                VoiceOrb(mode, 132.dp)
                VoiceStatus(mode.state)
                VoiceWords(mode, CoderTheme.type.title, TextAlign.Center)
                VoiceDetails(mode)
            }
        }
        VoiceControls(mode, view, stop, Modifier.padding(top = 12.dp))
    }
}

/** Voice mode in the composer's place, where a wide window keeps the transcript in view. */
@Composable
internal fun VoiceModePanel(mode: VoiceMode, view: ConversationView, stop: () -> Unit, close: () -> Unit, keyboard: () -> Unit) {
    BackHandler(onBack = close)
    KeepScreenOn(!mode.state.muted)
    Column(Modifier.fillMaxWidth().padding(8.dp).background(CoderTheme.colors.surfaceSecondary, RoundedCornerShape(16.dp)).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            VoiceOrb(mode, 48.dp)
            Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
                VoiceStatus(mode.state)
                VoiceWords(mode, CoderTheme.type.body, TextAlign.Start, maxLines = 3)
            }
            RoundButton(R.drawable.ic_keyboard, stringResource(R.string.voice_mode_keyboard), onClick = keyboard)
            RoundButton(R.drawable.ic_queue_remove, stringResource(R.string.voice_mode_close), onClick = close)
        }
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()), Arrangement.spacedBy(12.dp)) { VoiceDetails(mode) }
        VoiceControls(mode, view, stop)
    }
}

// Nobody touches the screen in a conversation, and voice mode ends when it turns off.
@Composable
private fun KeepScreenOn(on: Boolean) {
    val view = LocalView.current
    DisposableEffect(view, on) {
        view.keepScreenOn = on
        onDispose { view.keepScreenOn = false }
    }
}

@Composable
private fun VoiceOrb(mode: VoiceMode, size: Dp) {
    val state = mode.state
    val colors = CoderTheme.colors
    val scale = animateFloatAsState(if (state.muted) 1f else 1f + 0.25f * mode.level, tween(120))
    Box(Modifier.size(size).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        Box(Modifier.fillMaxSize().graphicsLayer {
            scaleX = scale.value
            scaleY = scale.value
        }.background(colors.surfaceTertiary, CircleShape))
        Icon(painterResource(when {
            state.phase == VoicePhase.Speaking -> R.drawable.ic_speaker
            state.muted -> R.drawable.ic_voice_off
            state.phase == VoicePhase.Sending -> R.drawable.ic_up
            else -> R.drawable.ic_waveform
        }), null, Modifier.fillMaxSize(0.36f), tint = colors.contentPrimary)
    }
}

@Composable
private fun VoiceStatus(state: VoiceState) {
    val colors = CoderTheme.colors
    val text = stringResource(when {
        state.phase == VoicePhase.Speaking -> R.string.voice_mode_speaking
        state.muted -> R.string.voice_mode_muted
        state.phase == VoicePhase.Sending -> R.string.voice_mode_sending
        state.working -> R.string.voice_mode_working
        else -> R.string.voice_listening
    })
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (state.working && !state.muted && state.phase == VoicePhase.Listening) CoderSpinner(12.dp, colors.contentLink, label = null)
        // TalkBack would talk over the answer if it read every change.
        Text(text, if (state.muted) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier,
            style = CoderTheme.type.label, color = colors.contentSecondary)
    }
}

// What the user says, what is read aloud, or a hint.
@Composable
private fun VoiceWords(mode: VoiceMode, style: TextStyle, align: TextAlign, maxLines: Int = Int.MAX_VALUE) {
    val state = mode.state
    val colors = CoderTheme.colors
    val words = state.caption ?: state.transcript.trim().ifEmpty { null }
    if (words == null && state.muted) return
    val hint = when {
        state.question?.current?.options.isNullOrEmpty().not() -> R.string.voice_mode_hint_question
        mode.waitsForTap -> R.string.voice_mode_hint_tap
        else -> R.string.voice_mode_hint_pause
    }
    Text(words ?: stringResource(hint), style = if (words == null) CoderTheme.type.bodySmall else style, textAlign = align,
        color = if (words == null || state.caption != null) colors.contentSecondary else colors.contentPrimary,
        maxLines = maxLines, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun VoiceDetails(mode: VoiceMode) {
    val state = mode.state
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val context = LocalContext.current
    state.question?.let { question ->
        val current = question.current
        Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
            Text(current.question.ifEmpty { stringResource(R.string.question_missing) }, style = type.listTitle)
            current.options.forEachIndexed { index, option ->
                val chosen = question.proposed == index
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                    .background(if (chosen) colors.surfaceQuaternary else colors.surfaceTertiary)
                    .selectable(chosen, role = Role.Button) { mode.choose(index) }
                    .heightIn(min = 48.dp).padding(horizontal = 12.dp, vertical = 8.dp),
                    Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    Text("${index + 1}", style = type.caption, color = colors.contentSecondary)
                    Text(option.label.ifEmpty { stringResource(R.string.question_option, index + 1) }, Modifier.weight(1f), style = type.bodySmall)
                    if (chosen) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), tint = colors.contentPrimary)
                }
            }
        }
    }
    if (state.stillLoading) VoiceNotice(R.string.voice_mode_still_loading, R.string.chat_retry, mode::retry)
    else if (state.sendFailed) VoiceNotice(R.string.voice_mode_send_failed, R.string.chat_retry, mode::retry)
    when (state.micFailure) {
        MicFailure.Denied -> VoiceNotice(R.string.voice_denied, R.string.voice_mode_app_settings) { context.openAppSettings() }
        MicFailure.Failed -> VoiceNotice(R.string.voice_failed)
        MicFailure.NoLanguage -> VoiceNotice(R.string.voice_mode_no_language)
        null -> Unit
    }
    if (state.noVoice) VoiceNotice(R.string.voice_mode_no_speech)
}

@Composable
private fun VoiceNotice(text: Int, action: Int? = null, onAction: () -> Unit = {}) {
    val colors = CoderTheme.colors
    FlowRow(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), itemVerticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(text), Modifier.semantics { liveRegion = LiveRegionMode.Assertive }, style = CoderTheme.type.bodySmall,
            color = colors.contentDestructive)
        if (action != null) TextButton(onClick = onAction) { Text(stringResource(action)) }
    }
}

@Composable
private fun VoiceControls(mode: VoiceMode, view: ConversationView, stop: () -> Unit, modifier: Modifier = Modifier) {
    val state = mode.state
    Row(modifier, Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
        RoundButton(if (state.muted) R.drawable.ic_voice_off else R.drawable.ic_voice,
            stringResource(if (state.muted) R.string.voice_mode_unmute else R.string.voice_mode_mute), onClick = mode::toggleMute)
        RoundButton(R.drawable.ic_speaker_off, stringResource(R.string.voice_mode_stop_speaking),
            enabled = state.phase == VoicePhase.Speaking, onClick = mode::stopSpeaking)
        if (state.working && !state.canSend) RoundButton(R.drawable.ic_stop,
            stringResource(if (view.interrupting) R.string.composer_interrupting else R.string.composer_stop),
            enabled = view.canInterrupt, inverted = true, onClick = stop)
        else RoundButton(R.drawable.ic_up, stringResource(R.string.composer_send), enabled = state.canSend, inverted = true, onClick = mode::send)
    }
}

@Composable
private fun RoundButton(icon: Int, label: String, enabled: Boolean = true, inverted: Boolean = false, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    Box(Modifier.size(48.dp).alpha(if (enabled) 1f else 0.4f).clip(CircleShape)
        .background(if (inverted) colors.surfaceInvert else colors.surfaceTertiary)
        .clickable(enabled, role = Role.Button, onClick = onClick).semantics { contentDescription = label },
        contentAlignment = Alignment.Center) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), tint = if (inverted) colors.contentInvert else colors.contentPrimary)
    }
}
