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
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.Request
import org.json.JSONObject

@Composable
internal fun PersonalSettings(session: Session, onExpired: () -> Unit, onBack: () -> Unit) {
    val requests = remember(session) { PersonalSettingsRequests(session.account.origin) }
    SettingsPage(R.string.personal_settings_title, onBack, R.string.personal_footer) {
        PersonalInstructions(session, requests, onExpired)
        PreferenceControls(session, requests, onExpired)
    }
}

@Composable
private fun PersonalInstructions(session: Session, requests: PersonalSettingsRequests, onExpired: () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var revision by remember { mutableIntStateOf(0) }
    var prompt by remember { mutableStateOf<String?>(null) }
    var draft by retain(session) { mutableStateOf<String?>(null) }
    var failed by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var saveFailed by remember { mutableStateOf(false) }
    var saved by remember { mutableStateOf(false) }
    LaunchedEffect(session, lifecycle, revision) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            if (saving) return@repeatOnLifecycle
            failed = false
            try {
                val previous = prompt
                val loaded = optionalRequest { parseUserPrompt(JSONObject(session.get(requests.userPrompt))) }
                if (!saving && previous == prompt) {
                    if (loaded != null) prompt = loaded else failed = true
                }
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    LaunchedEffect(saved) {
        if (saved) {
            delay(2500)
            saved = false
        }
    }
    fun edit(value: String) {
        draft = value.takeUnless { it == prompt }
        saved = false
        saveFailed = false
    }
    fun save() {
        val text = draft ?: return
        if (saving) return
        saving = true
        saveFailed = false
        scope.launch {
            try {
                val result = optionalRequest { parseUserPrompt(JSONObject(session.request(requests.prompt(text)))) }
                if (result == null) saveFailed = true else {
                    prompt = result
                    draft = null
                    saved = true
                }
            } catch (_: SessionExpired) {
                onExpired()
            } finally {
                saving = false
            }
        }
    }
    Column(Modifier.fillMaxWidth().border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.personal_instructions_title), Modifier.weight(1f), style = type.listTitle)
            SettingsHelp(R.string.personal_instructions_title, R.string.personal_instructions_help)
        }
        if (failed) SettingsLoadError { revision++ }
        val loaded = prompt
        if (loaded == null) {
            if (!failed) Text(stringResource(R.string.personal_instructions_loading), style = type.caption)
            return@Column
        }
        val text = draft ?: loaded
        OutlinedTextField(value = text, onValueChange = ::edit, enabled = !saving,
            placeholder = { Text(stringResource(R.string.personal_instructions_placeholder), style = type.body) },
            textStyle = type.body, minLines = 3, maxLines = 10,
            modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(8.dp),
            colors = OutlinedTextFieldDefaults.colors(focusedBorderColor = colors.contentLink,
                unfocusedBorderColor = colors.borderDefault, cursorColor = colors.contentLink))
        val invisible = remember(text) { countInvisibleCharacters(text) }
        if (invisible > 0) Text(pluralStringResource(R.plurals.personal_invisible, invisible, invisible),
            style = type.caption, color = colors.contentWarning)
        if (saved) Text(stringResource(R.string.personal_instructions_saved), style = type.bodySmall, color = colors.contentSuccess)
        if (text != loaded) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            TextButton(onClick = { edit("") }, enabled = !saving && text.isNotEmpty()) {
                Text(stringResource(R.string.personal_instructions_clear))
            }
            Button(onClick = ::save, enabled = !saving) { Text(stringResource(R.string.personal_instructions_save)) }
        }
        if (saveFailed) SaveFailed(R.string.personal_instructions_failed)
    }
}

@Composable
private fun PreferenceControls(session: Session, requests: PersonalSettingsRequests, onExpired: () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val scope = rememberCoroutineScope()
    var revision by remember { mutableIntStateOf(0) }
    var prefs by remember { mutableStateOf<DisplayPreferences?>(null) }
    var failed by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Int?>(null) }
    // Each PUT returns all fields, so overlapping writes could restore an older snapshot.
    LaunchedEffect(session, lifecycle, revision) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            if (saving) return@repeatOnLifecycle
            failed = false
            try {
                val previous = prefs
                val result = optionalRequest { parsePreferences(JSONObject(session.get(requests.preferences))) }
                if (!saving && previous == prefs) {
                    if (result != null) prefs = result else failed = true
                }
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    fun save(request: Request, failure: Int) {
        if (saving) return
        saving = true
        error = null
        scope.launch {
            try {
                val updated = optionalRequest { parsePreferences(JSONObject(session.request(request))) }
                if (updated == null) error = failure else {
                    prefs = updated
                    revision++
                }
            } catch (_: SessionExpired) {
                onExpired()
            } finally {
                saving = false
            }
        }
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    if (failed) SettingsLoadError { revision++ }
    val current = prefs
    if (current == null) {
        if (!failed) CoderSpinner()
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
    if (current.collapseSteps != null) {
        SwitchGroup(listOf(SwitchRowSpec(R.string.personal_collapse_title, R.string.personal_collapse_help,
            current.collapseSteps, !saving) { save(requests.collapse(it), R.string.personal_collapse_failed) }))
        if (error == R.string.personal_collapse_failed) SaveFailed(R.string.personal_collapse_failed)
    }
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
