package com.coder.agents.ui

import android.text.format.DateFormat
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TimePicker
import androidx.compose.material3.TimePickerColors
import androidx.compose.material3.TimePickerDefaults
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.AutostartForm
import com.coder.agents.workspaces.ScheduleModel
import com.coder.agents.workspaces.ScheduleProblem
import com.coder.agents.workspaces.TemplateSchedule
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.scheduleZones
import java.time.DayOfWeek
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle

// "Schedule" (WorkspaceSchedulePage.tsx, DECISIONS P78). canEdit is null until
// the viewer's access loaded.
@Composable
internal fun ScheduleSheet(model: ScheduleModel, row: Workspace, canEdit: Boolean?, onDismiss: () -> Unit, onSave: () -> Unit) {
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(model, attempt) { if (model.template == null && !row.prebuild) model.load() }
    val title = stringResource(R.string.schedule_title)
    // Stays open during a save, so a failure has a place to show.
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }, canHide = { !model.saving }) {
        Text(title, Modifier.padding(start = 20.dp, end = 20.dp, bottom = 12.dp).semantics { heading() }, style = CoderTheme.type.heading)
        Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
            val template = model.template
            val failure = model.failure
            when {
                row.prebuild -> Hint(stringResource(R.string.schedule_prebuild))
                template != null -> {
                    if (canEdit == false) Hint(stringResource(R.string.schedule_no_permission))
                    val enabled = canEdit == true && !model.saving
                    AutostartSection(model.autostart, R.string.schedule_autostart_detail, model.startProblem, enabled && template.autostart,
                        R.string.schedule_autostart_blocked.takeIf { !template.autostart }, template.days,
                        onSwitch = model::setAutostart, onEdit = { model.autostart = it })
                    AutostopSection(model, template, enabled && template.autostop)
                    model.saveError?.let { SaveError(it) }
                    if (canEdit != false && (template.autostart || template.autostop)) {
                        Button(onClick = onSave, Modifier.fillMaxWidth(), enabled = canEdit == true && model.canSave) {
                            if (model.saving) CoderSpinner(label = null) else Text(stringResource(R.string.schedule_save), style = CoderTheme.type.button)
                        }
                    }
                }
                failure != null -> WorkspaceError(failure) { attempt++ }
                else -> Box(Modifier.fillMaxWidth().heightIn(min = 96.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
            }
        }
    }
}

@Composable
internal fun ScheduleDayChips(
    selected: Set<DayOfWeek>,
    modifier: Modifier = Modifier,
    available: Set<DayOfWeek> = DayOfWeek.entries.toSet(),
    enabled: Boolean = true,
    onChange: (Set<DayOfWeek>) -> Unit,
) {
    FlowRow(modifier, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val locale = LocalConfiguration.current.locales[0]
        for (day in DayOfWeek.entries) {
            val picked = day in selected
            val name = day.getDisplayName(TextStyle.FULL_STANDALONE, locale)
            AgentChip(day.getDisplayName(TextStyle.SHORT_STANDALONE, locale), picked,
                { onChange(if (picked) selected - day else selected + day) },
                Modifier.semantics { contentDescription = name }, enabled = enabled && day in available)
        }
    }
}

// The account's default shows the fields of a part that is off too
// (keepsFields). Editing one of them turns the part on.
@Composable
internal fun AutostartSection(form: AutostartForm, detail: Int, problem: ScheduleProblem?, enabled: Boolean, blocked: Int? = null,
    days: Set<DayOfWeek> = DayOfWeek.entries.toSet(), keepsFields: Boolean = false, onSwitch: (Boolean) -> Unit, onEdit: (AutostartForm) -> Unit) {
    val shown = form.on || keepsFields
    val editable = enabled && shown
    val fade = Modifier.alpha(if (form.on) 1f else 0.6f)
    var pickingTime by remember { mutableStateOf(false) }
    var pickingZone by remember { mutableStateOf(false) }
    ScheduleSection(R.string.schedule_autostart, stringResource(detail)) {
        SettingsGroup {
            ScheduleSwitch(R.string.schedule_autostart_enable, blocked, form.on, enabled, onSwitch)
            if (shown) Column(fade) {
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                ValueRow(R.string.schedule_time, form.time?.let { timeText(it) } ?: stringResource(R.string.schedule_not_set), editable) { pickingTime = true }
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
                ValueRow(R.string.schedule_zone, form.zone, editable) { pickingZone = true }
            }
        }
        if (shown) ScheduleDayChips(form.days, modifier = fade, available = days, enabled = editable) {
            onEdit(form.copy(days = it))
        }
        problem?.let { ProblemText(it) }
    }
    if (pickingTime && editable) TimeDialog(form.time ?: LocalTime.of(9, 30), { pickingTime = false }) {
        pickingTime = false
        onEdit(form.copy(time = it))
    }
    if (pickingZone && editable) ZonePicker(form.zone, { pickingZone = false }) {
        pickingZone = false
        onEdit(form.copy(zone = it))
    }
}

@Composable
private fun AutostopSection(model: ScheduleModel, template: TemplateSchedule, enabled: Boolean) {
    val form = model.autostop
    val bump = template.activityBump.takeIf { it >= 60_000 }?.let { durationText(it) }
    val detail = stringResource(R.string.schedule_autostop_detail)
    ScheduleSection(R.string.schedule_autostop,
        if (bump == null) detail else detail + " " + stringResource(R.string.schedule_autostop_bump, bump)) {
        SettingsGroup {
            ScheduleSwitch(R.string.schedule_autostop_enable,
                R.string.schedule_autostop_blocked.takeIf { !template.autostop }, form.on, enabled, model::setAutostop)
        }
        val problem = model.stopProblem
        if (form.on) OutlinedTextField(form.hours, { model.autostop = form.copy(hours = it) }, Modifier.fillMaxWidth(), enabled = enabled,
            label = { Text(stringResource(R.string.schedule_hours)) }, textStyle = CoderTheme.type.body, singleLine = true,
            isError = problem != null, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            supportingText = {
                val ttl = form.ttl
                if (problem != null) Text(problemText(problem))
                else if (ttl != null) Text(stringResource(R.string.schedule_stop_after, durationText(ttl)))
            },
            shape = RoundedCornerShape(12.dp), colors = OutlinedTextFieldDefaults.colors(
                unfocusedBorderColor = CoderTheme.colors.borderControl, focusedBorderColor = CoderTheme.colors.contentLink,
                focusedLabelColor = CoderTheme.colors.contentLink))
        else Hint(stringResource(R.string.schedule_never_stops))
    }
}

@Composable
internal fun ScheduleSection(title: Int, detail: String?, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(title), Modifier.semantics { heading() }, style = CoderTheme.type.listTitle)
            if (detail != null) Text(detail, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        content()
    }
}

@Composable
internal fun ScheduleSwitch(title: Int, blocked: Int?, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange)
        .heightIn(min = 56.dp).padding(vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(title), style = CoderTheme.type.body)
            if (blocked != null) Text(stringResource(blocked), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        Switch(checked, onCheckedChange = null, enabled = enabled, colors = coderSwitchColors())
    }
}

@Composable
internal fun ValueRow(
    title: Int,
    value: String?,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    loading: Boolean = false,
    showChevron: Boolean = false,
    onClick: () -> Unit,
) {
    Row(
        modifier.fillMaxWidth().clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .heightIn(min = 48.dp).alpha(if (enabled) 1f else 0.6f),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(stringResource(title), style = CoderTheme.type.body)
        Text(value.orEmpty(), Modifier.weight(1f), style = CoderTheme.type.body,
            color = if (selected) CoderTheme.colors.contentPrimary else CoderTheme.colors.contentSecondary,
            textAlign = TextAlign.End, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        when {
            loading -> CoderSpinner(size = 16.dp, label = null)
            showChevron -> Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp),
                tint = CoderTheme.colors.contentSecondary)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TimeDialog(time: LocalTime, onDismiss: () -> Unit, onPick: (LocalTime) -> Unit) {
    val state = rememberTimePickerState(time.hour, time.minute, DateFormat.is24HourFormat(LocalContext.current))
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.schedule_time), style = CoderTheme.type.heading) },
        text = { Box(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) { TimePicker(state, colors = timePickerColors()) } },
        confirmButton = { TextButton(onClick = { onPick(LocalTime.of(state.hour, state.minute)) }) { Text(stringResource(android.R.string.ok)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun timePickerColors(): TimePickerColors {
    val colors = CoderTheme.colors
    return TimePickerDefaults.colors(
        clockDialColor = colors.surfaceTertiary,
        periodSelectorBorderColor = colors.borderControl,
        periodSelectorSelectedContainerColor = colors.surfaceQuaternary,
        periodSelectorSelectedContentColor = colors.contentPrimary,
        periodSelectorContainerColor = Color.Transparent,
        periodSelectorContentColor = colors.contentSecondary,
        timeSelectorSelectedContainerColor = colors.surfaceQuaternary,
        timeSelectorSelectedContentColor = colors.contentPrimary,
        timeSelectorContainerColor = colors.surfaceTertiary,
        timeSelectorContentColor = colors.contentPrimary,
    )
}

@Composable
internal fun ZonePicker(current: String, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    val title = stringResource(R.string.schedule_zone)
    val zones = remember { scheduleZones() }
    var search by remember { mutableStateOf("") }
    // City names have underscores.
    val term = search.trim().replace(' ', '_')
    val shown = remember(term) { zones.filter { it.contains(term, ignoreCase = true) } }
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Text(title, Modifier.padding(horizontal = 16.dp).semantics { heading() }, style = CoderTheme.type.heading)
        SearchField(search, { search = it }, stringResource(R.string.schedule_zone_search), Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
            if (shown.isEmpty()) item { Text(stringResource(R.string.schedule_zone_none), style = CoderTheme.type.bodySmall) }
            items(shown, key = { it }) { zone ->
                Row(Modifier.fillMaxWidth().selectable(zone == current, role = Role.RadioButton) { onPick(zone) }.heightIn(min = 48.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(zone, Modifier.weight(1f), style = CoderTheme.type.body)
                    if (zone == current) Icon(painterResource(R.drawable.ic_check), null)
                }
            }
        }
    }
}

// The question the web asks after new hours are saved for a running workspace.
@Composable
internal fun ScheduleRestartDialog(onDismiss: () -> Unit, onRestart: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.schedule_restart_title), style = CoderTheme.type.heading) },
        text = { Text(stringResource(R.string.schedule_restart_detail), style = CoderTheme.type.body) },
        confirmButton = { TextButton(onClick = onRestart) { Text(stringResource(R.string.schedule_restart)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.schedule_restart_later)) } },
    )
}

@Composable
internal fun Hint(text: String) =
    Text(text, Modifier.padding(horizontal = 4.dp), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)

@Composable
private fun ProblemText(problem: ScheduleProblem) =
    Text(problemText(problem), Modifier.padding(horizontal = 4.dp).semantics { liveRegion = LiveRegionMode.Polite },
        style = CoderTheme.type.caption, color = CoderTheme.colors.contentDestructive)

@Composable
private fun problemText(problem: ScheduleProblem) = stringResource(when (problem) {
    ScheduleProblem.Time -> R.string.schedule_need_time
    ScheduleProblem.Days -> R.string.schedule_need_day
    ScheduleProblem.Hours -> R.string.schedule_need_hours
    ScheduleProblem.TooManyHours -> R.string.schedule_too_many_hours
})

@Composable
internal fun SaveError(error: Exception) {
    val http = error as? HttpFailure
    Box(Modifier.padding(horizontal = 4.dp).semantics { liveRegion = LiveRegionMode.Assertive }) {
        ErrorLines(http?.apiMessage?.ifBlank { null } ?: stringResource(R.string.schedule_failed), http?.detail)
    }
}

@Composable
internal fun timeText(time: LocalTime): String {
    val locale = LocalConfiguration.current.locales[0]
    val skeleton = if (DateFormat.is24HourFormat(LocalContext.current)) "Hm" else "hma"
    return remember(time, locale, skeleton) {
        time.format(DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, skeleton), locale))
    }
}

@Composable
internal fun durationText(millis: Long): String {
    val total = millis / 60_000
    val days = (total / 1_440).toInt()
    val hours = (total / 60 % 24).toInt()
    val minutes = (total % 60).toInt()
    return listOfNotNull(
        if (days > 0) pluralStringResource(R.plurals.schedule_days, days, days) else null,
        if (hours > 0) pluralStringResource(R.plurals.receipt_hours, hours, hours) else null,
        if (minutes > 0) pluralStringResource(R.plurals.receipt_minutes, minutes, minutes) else null,
    ).joinToString(" ")
}
