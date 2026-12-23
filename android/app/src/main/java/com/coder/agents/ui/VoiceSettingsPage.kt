package com.coder.agents.ui

import android.speech.tts.Voice
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.SendPause
import com.coder.agents.conversation.VoiceSettings
import com.coder.agents.ui.theme.CoderTheme
import java.text.NumberFormat
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

@Composable
internal fun SendPause.label(): String = when (this) {
    SendPause.One -> stringResource(R.string.voice_pause_second)
    SendPause.Tap -> stringResource(R.string.voice_pause_tap)
    else -> stringResource(R.string.voice_pause_seconds, NumberFormat.getInstance().format(checkNotNull(millis) / 1000.0))
}

@Composable
internal fun VoiceSettingsPage(onBack: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.voicePreferences() }
    var settings by remember { mutableStateOf(VoiceSettings.load(prefs)) }
    val speech = remember { DeviceSpeech(context, settings) }
    DisposableEffect(speech) { onDispose { speech.close() } }
    val voices by produceState(emptyList<Voice>(), speech) { value = speech.voices() }
    val scope = rememberCoroutineScope()
    var sample by remember { mutableStateOf<Job?>(null) }
    val line = stringResource(R.string.voice_sample)
    fun change(next: VoiceSettings, listen: Boolean = false) {
        settings = next
        next.save(prefs)
        if (!listen) return
        sample?.cancel()
        speech.settings = next
        // Engine voices have no readable names, so the choice says how it sounds.
        sample = scope.launch { speech.speak(line) }
    }
    SettingsPage(R.string.voice_settings, onBack) {
        ChoiceField(stringResource(R.string.voice_pause), SendPause.entries, settings.pause, { it.label() }) { change(settings.copy(pause = it)) }
        Text(stringResource(R.string.voice_pause_footer), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        Spacer(Modifier.height(4.dp))
        VoiceChoice(voices, settings.voice) { change(settings.copy(voice = it), listen = true) }
        ChoiceField(stringResource(R.string.voice_speed), VoiceSettings.speeds.map(::Speed), Speed(settings.speed), { speed ->
            if (speed.rate == null) stringResource(R.string.voice_default)
            else stringResource(R.string.voice_speed_value, NumberFormat.getInstance().format(speed.rate))
        }) { change(settings.copy(speed = it.rate), listen = true) }
        SwitchGroup(listOf(SwitchRowSpec(R.string.voice_steps, R.string.voice_steps_sub, settings.steps, true) {
            change(settings.copy(steps = it))
        }))
    }
}

// ChoiceField shows null as no choice. Here null is the default.
private data class Speed(val rate: Float?)
private data class VoiceOption(val id: String?, val label: String)

@Composable
private fun VoiceChoice(voices: List<Voice>, current: String?, onSelect: (String?) -> Unit) {
    val named = voices.groupBy { it.locale }.flatMap { (locale, all) ->
        all.mapIndexed { index, voice -> VoiceOption(voice.name, stringResource(R.string.voice_voice_named, locale.displayName, index + 1)) }
    }
    val options = listOf(VoiceOption(null, stringResource(R.string.voice_default))) + named
    ChoiceField(stringResource(R.string.voice_voice), options, options.firstOrNull { it.id == current } ?: options.first(), { it.label }) { onSelect(it.id) }
}
