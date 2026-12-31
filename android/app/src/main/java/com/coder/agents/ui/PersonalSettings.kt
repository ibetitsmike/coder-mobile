package com.coder.agents.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.countServerInvisibleCharacters
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.Request

@Composable
internal fun PersonalSettings(session: Session, onBack: () -> Unit) {
    val instructions = retain(session) { PersonalInstructions(session) }
    val display = remember(session) { DisplaySettings(session) }
    SettingsPage(R.string.personal_settings_title, onBack, R.string.personal_footer) {
        InstructionsEditor(instructions)
        PreferenceControls(display)
    }
}

@Composable
private fun InstructionsEditor(state: PersonalInstructions) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(state, lifecycle, revision) { lifecycle.repeatOnStart { state.load() } }
    LaunchedEffect(state.saved) {
        if (state.saved) {
            delay(2500)
            state.saved = false
        }
    }
    Column(Modifier.fillMaxWidth().border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.personal_instructions_title), Modifier.weight(1f), style = type.listTitle)
            SettingsHelp(R.string.personal_instructions_title, R.string.personal_instructions_help)
        }
        if (state.failed) SettingsLoadError { revision++ }
        val loaded = state.stored
        if (loaded == null) {
            if (!state.failed) Text(stringResource(R.string.personal_instructions_loading), style = type.caption)
            return@Column
        }
        val text = state.draft ?: loaded
        OutlinedTextField(value = text, onValueChange = state::edit, enabled = !state.saving,
            placeholder = { Text(stringResource(R.string.personal_instructions_placeholder), style = type.body) },
            textStyle = type.body, minLines = 3, maxLines = 10,
            modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(8.dp),
            colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = colors.contentLink,
                unfocusedBorderColor = colors.borderDefault, cursorColor = colors.contentLink))
        val invisible = remember(text) { countServerInvisibleCharacters(text) }
        if (invisible > 0) Text(pluralStringResource(R.plurals.personal_invisible, invisible, invisible),
            style = type.caption, color = colors.contentWarning)
        if (state.saved) Text(stringResource(R.string.personal_instructions_saved), style = type.bodySmall, color = colors.contentSuccess)
        if (text != loaded) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            TextButton(onClick = { state.edit("") }, enabled = !state.saving && text.isNotEmpty()) {
                Text(stringResource(R.string.personal_instructions_clear))
            }
            Button(onClick = { scope.launch { state.save() } }, enabled = !state.saving) { Text(stringResource(R.string.personal_instructions_save)) }
        }
        if (state.saveFailed) SaveFailed(R.string.personal_instructions_failed)
    }
}

@Composable
private fun PreferenceControls(state: DisplaySettings) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(state, lifecycle, revision) { lifecycle.repeatOnStart { state.load() } }
    fun save(request: Request, failure: Int) {
        scope.launch { state.save(request, failure) }
    }
    val requests = state.requests
    val saving = state.saving
    val error = state.saveError
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    if (state.failed) SettingsLoadError { revision++ }
    val current = state.current
    if (current == null) {
        if (!state.failed) CoderSpinner()
        return
    }
    Text(stringResource(R.string.personal_display_label), style = type.label, color = colors.contentSecondary)
    val modes = listOf(DisplayPreferences.Auto, DisplayPreferences.Expanded, DisplayPreferences.Collapsed)
    DisplayModeGroup(R.string.personal_thinking_title, R.string.personal_thinking_help, !saving,
        listOf(DisplayPreferences.Auto, DisplayPreferences.Preview, DisplayPreferences.Expanded, DisplayPreferences.Collapsed),
        current.thinking) { save(requests.thinking(it), R.string.personal_thinking_failed) }
    if (error == R.string.personal_thinking_failed) SaveFailed(R.string.personal_thinking_failed)
    DisplayModeGroup(R.string.personal_shell_title, R.string.personal_shell_help, !saving, modes, current.shell) {
        save(requests.shell(it), R.string.personal_shell_failed)
    }
    if (error == R.string.personal_shell_failed) SaveFailed(R.string.personal_shell_failed)
    DisplayModeGroup(R.string.personal_diff_title, R.string.personal_diff_help, !saving, modes, current.diff) {
        save(requests.diff(it), R.string.personal_diff_failed)
    }
    if (error == R.string.personal_diff_failed) SaveFailed(R.string.personal_diff_failed)
    Text(stringResource(R.string.personal_shortcut_label), style = type.label, color = colors.contentSecondary)
    SwitchGroup(listOf(SwitchRowSpec(R.string.personal_shortcut_title, R.string.personal_shortcut_help,
        current.modifierEnter, !saving) { save(requests.shortcut(it), R.string.personal_shortcut_failed) }))
    if (error == R.string.personal_shortcut_failed) SaveFailed(R.string.personal_shortcut_failed)
}

@Composable
internal fun SettingsLoadError(retry: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(stringResource(R.string.chat_load_failed), Modifier.weight(1f), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentDestructive)
        TextButton(onClick = retry) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun SaveFailed(message: Int) {
    Text(stringResource(message), style = CoderTheme.type.caption, color = CoderTheme.colors.contentDestructive)
}

@Composable
private fun DisplayModeGroup(title: Int, help: Int, enabled: Boolean, options: List<String>, mode: String, onSelect: (String) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        ChoiceField(stringResource(title), options, mode, { modeLabel(it) }, Modifier.weight(1f), enabled, onSelect = onSelect)
        SettingsHelp(title, help)
    }
}

@Composable
private fun modeLabel(mode: String): String = when (mode) {
    DisplayPreferences.Auto -> stringResource(R.string.personal_mode_auto)
    DisplayPreferences.Preview -> stringResource(R.string.personal_mode_preview)
    DisplayPreferences.Expanded -> stringResource(R.string.personal_mode_expanded)
    DisplayPreferences.Collapsed -> stringResource(R.string.personal_mode_collapsed)
    else -> mode
}
