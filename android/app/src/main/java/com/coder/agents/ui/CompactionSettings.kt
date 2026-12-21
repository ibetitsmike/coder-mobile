package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch
import org.json.JSONObject

@Composable
internal fun CompactionSettings(session: Session, onExpired: () -> Unit, onBack: () -> Unit) {
    var groups by remember(session) { mutableStateOf<Map<Organization, CompactionGroup?>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    LaunchedEffect(session, revision) {
        failed = false
        try {
            groups = optionalRequest { session.compactionGroups() }
            failed = groups == null
        } catch (_: SessionExpired) { onExpired() }
    }
    SettingsPage(R.string.settings_compaction, onBack, R.string.threshold_help) {
        val loaded = groups
        when {
            failed -> SettingsLoadError { revision++ }
            loaded == null -> CoderSpinner()
            loaded.isEmpty() -> Text(stringResource(R.string.threshold_empty))
            else -> {
                if (loaded.containsValue(null)) SettingsLoadError { revision++ }
                OrganizationChoice(loaded.filterValues { it != null }.keys.toList()) { organization ->
                    val group = requireNotNull(loaded[organization])
                    if (group.settings.unavailable) Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.threshold_override_failed), Modifier.weight(1f),
                            color = CoderTheme.colors.contentWarning)
                        TextButton(onClick = { revision++ }) { Text(stringResource(R.string.chat_retry)) }
                    }
                    ThresholdEditor(session, group, onExpired) { personal ->
                        groups = loaded.mapValues { (_, entry) ->
                            entry?.copy(settings = entry.settings.copy(personal = personal))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ThresholdEditor(session: Session, group: CompactionGroup, onExpired: () -> Unit,
    onSaved: (Map<String, Double>) -> Unit) {
    val scope = rememberCoroutineScope()
    val catalog = group.catalog
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val model = catalog.selected(selected, null) ?: return
    val stored = group.settings.personal[model.id]?.toInt()
    val initial = stored?.toString().orEmpty()
    val default = model.compressionThreshold?.toInt()
    var draft by rememberSaveable(model.id, initial) { mutableStateOf(initial) }
    var saving by remember { mutableStateOf(false) }
    var error by remember(model.id) { mutableStateOf<Int?>(null) }
    val value = parseThreshold(draft)
    val dirty = draft != initial
    val invalid = value == null && (draft.isNotEmpty() || dirty)
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    fun save(percent: Int?) {
        saving = true
        error = null
        scope.launch {
            try {
                val request = session.account.origin.changeThreshold(model.id, percent)
                val updated = optionalRequest {
                    session.request(request)
                    val result = JSONObject(session.get(session.account.origin.compactionThresholds))
                    ContextSettings.decode(result, null).personal
                }
                if (updated != null) onSaved(updated)
                else error = if (percent == null) R.string.threshold_reset_failed else R.string.threshold_save_failed
            } catch (_: SessionExpired) { onExpired() }
            finally { saving = false }
        }
    }
    var choosing by remember { mutableStateOf(false) }
    Text(stringResource(R.string.threshold_model), style = type.label, color = colors.contentSecondary)
    OutlinedCard(onClick = { choosing = true }, enabled = !saving && !dirty,
        shape = RoundedCornerShape(12.dp), colors = CardDefaults.outlinedCardColors(containerColor = colors.surfacePrimary)) {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(model.label, style = type.barTitle)
                Text(model.provider, style = type.listSupporting, color = colors.contentSecondary)
            }
            Icon(painterResource(R.drawable.ic_conversation_chevron), stringResource(R.string.picker_title),
                Modifier.size(20.dp).disclosure(expanded = true), tint = colors.contentSecondary)
        }
    }
    if (choosing) ModelPickerSheet(catalog.options, model, onModel = {
        selected = it
        choosing = false
    }, onDismiss = { choosing = false })
    OutlinedTextField(value = draft, onValueChange = { draft = it }, label = { Text(stringResource(R.string.threshold_title)) },
        shape = RoundedCornerShape(12.dp),
        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl, focusedBorderColor = colors.contentLink),
        suffix = { Text("%") }, singleLine = true, enabled = !saving, isError = invalid,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth(),
        placeholder = { default?.let { Text(it.toString()) } })
    if (invalid) Text(stringResource(R.string.threshold_invalid), color = colors.contentDestructive, style = type.bodySmall)
    if (dirty && value == 100) Text(stringResource(R.string.threshold_disabled), style = type.bodySmall, color = colors.contentWarning)
    if (default != null) Row {
        Text(stringResource(R.string.threshold_default), Modifier.weight(1f), style = type.listTitle)
        Text("$default%", style = type.body)
    }
    if (!invalid) {
        val effective = group.effective(model, value)
        Text(stringResource(R.string.threshold_effective), style = type.label, color = colors.contentSecondary)
        Text(if (effective == null) stringResource(R.string.threshold_off) else compactionLabel(effective), style = type.body)
    }
    error?.let { Text(stringResource(it), color = colors.contentDestructive) }
    if (dirty) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
        TextButton(onClick = { draft = initial; error = null }, enabled = !saving) { Text(stringResource(android.R.string.cancel)) }
        Button(onClick = { save(value) }, enabled = !saving && value != null && value != stored) {
            Text(stringResource(R.string.personal_instructions_save))
        }
    } else if (stored != null && default != null) {
        OutlinedButton(onClick = { save(null) }, enabled = !saving) { Text(stringResource(R.string.threshold_reset, default)) }
    }
}
