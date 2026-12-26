package com.coder.agents.ui

import android.icu.text.ListFormatter
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Checkbox
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.AutostartForm
import com.coder.agents.workspaces.AutostopForm
import com.coder.agents.workspaces.DefaultSchedule
import com.coder.agents.workspaces.DefaultScheduleModel
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.dayRuns
import com.coder.agents.workspaces.parseAutostart
import com.coder.agents.workspaces.stopAfterOptions
import java.time.DayOfWeek
import java.time.format.TextStyle
import kotlinx.coroutines.launch

// UserWorkspaceSchedulePage.tsx (DECISIONS P80). Edits save by themselves.
@Composable
internal fun DefaultSchedulePage(model: DefaultScheduleModel, onBack: () -> Unit) {
    var attempt by remember { mutableIntStateOf(0) }
    var firstResume by remember(model) { mutableStateOf(true) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(model, attempt) { model.open(attempt > 0) }
    LaunchedEffect(model) { model.loadWorkspaces() }
    LifecycleResumeEffect(model) {
        if (firstResume) firstResume = false else model.refresh()
        onPauseOrDispose { }
    }
    LifecycleStartEffect(model) {
        model.shown = true
        onStopOrDispose {
            model.shown = false
            model.flush()
        }
    }
    SettingsPage(R.string.default_schedule_title, onBack) {
        Text(stringResource(R.string.default_schedule_description), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        if (model.changedElsewhere) {
            Text(stringResource(R.string.default_schedule_changed_elsewhere),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentWarning)
        }
        val form = model.form
        val saved = model.saved
        when {
            form != null && saved != null -> Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
                Summary(saved.form)
                model.saveError?.let {
                    Column {
                        SaveError(it)
                        TextButton(onClick = model::save) { Text(stringResource(R.string.chat_retry)) }
                    }
                }
                AutostartSection(form.autostart, R.string.default_schedule_autostart_detail, model.startProblem, enabled = true, keepsFields = true,
                    onSwitch = { on -> model.edit { it.copy(autostart = it.autostart.copy(on = on)) } },
                    onEdit = { next -> model.edit { it.copy(autostart = next.copy(on = true)) } })
                StopSection(form.autostop) { next -> model.edit { it.copy(autostop = next) } }
                if (saved.form.appliesToExisting || model.workspaces != null) ScopeSection(model, form)
                if (model.workspacesFailure != null) SettingsLoadError { scope.launch { model.loadWorkspaces() } }
            }
            model.failure != null -> SettingsLoadError { attempt++ }
            else -> CoderSpinner()
        }
    }
}

@Composable
private fun Summary(schedule: DefaultSchedule) {
    val colors = CoderTheme.colors
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = colors.surfaceSecondary) {
        Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(painterResource(R.drawable.ic_info), null, Modifier.size(20.dp), tint = colors.contentLink)
            Text(summaryText(schedule), Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = CoderTheme.type.bodySmall)
        }
    }
}

@Composable
private fun StopSection(form: AutostopForm, onEdit: (AutostopForm) -> Unit) =
    ScheduleSection(R.string.schedule_autostop, stringResource(R.string.default_schedule_autostop_detail)) {
        SettingsGroup {
            ScheduleSwitch(R.string.schedule_autostop_enable, null, form.on, true) { onEdit(form.copy(on = it)) }
        }
        ChoiceField(stringResource(R.string.default_schedule_stop_after), stopAfterOptions(form.hours), form.hours,
            { durationText(AutostopForm(true, it).ttl ?: 0) }, Modifier.alpha(if (form.on) 1f else 0.6f)) { onEdit(AutostopForm(true, it)) }
    }

@Composable
private fun ScopeSection(model: DefaultScheduleModel, form: DefaultSchedule) = ScheduleSection(R.string.default_schedule_scope, null) {
    val colors = CoderTheme.colors
    val rows = model.workspaces
    var picking by remember { mutableStateOf(false) }
    SettingsGroup {
        Row(Modifier.fillMaxWidth().toggleable(form.appliesToExisting, role = Role.Checkbox) { on -> model.edit { it.copy(appliesToExisting = on) } }
            .heightIn(min = 56.dp).padding(vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Checkbox(form.appliesToExisting, onCheckedChange = null)
            TwoLines(stringResource(R.string.default_schedule_apply), stringResource(R.string.default_schedule_apply_help), Modifier.weight(1f))
        }
        if (rows != null) {
            HorizontalDivider(color = colors.borderDefault)
            Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { picking = true }.heightIn(min = 56.dp).padding(vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                TwoLines(stringResource(R.string.default_schedule_exclude), stringResource(R.string.default_schedule_exclude_help), Modifier.weight(1f))
                Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(20.dp), tint = colors.contentSecondary)
            }
            for (row in rows) if (row.id in form.excluded) {
                HorizontalDivider(color = colors.borderDefault)
                Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    TwoLines(row.name, "${row.template} · ${scheduleLabel(row)}", Modifier.weight(1f))
                    IconButton(onClick = { model.edit { it.copy(excluded = it.excluded - row.id) } }) {
                        Icon(painterResource(R.drawable.ic_cross), stringResource(R.string.default_schedule_remove, row.name),
                            Modifier.size(20.dp), tint = colors.contentSecondary)
                    }
                }
            }
        }
    }
    if (model.allExcluded) Text(stringResource(R.string.default_schedule_all_excluded),
        Modifier.padding(horizontal = 4.dp).semantics { liveRegion = LiveRegionMode.Polite },
        style = CoderTheme.type.caption, color = colors.contentDestructive)
    if (picking && rows != null) ExcludePicker(rows.filter { it.id !in form.excluded }, { picking = false }) { row ->
        picking = false
        model.edit { it.copy(excluded = it.excluded + row.id) }
    }
}

@Composable
private fun TwoLines(title: String, detail: String, modifier: Modifier) = Column(modifier) {
    Text(title, style = CoderTheme.type.body)
    Text(detail, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
}

@Composable
private fun ExcludePicker(rows: List<Workspace>, onDismiss: () -> Unit, onPick: (Workspace) -> Unit) {
    val title = stringResource(R.string.default_schedule_exclude)
    var search by remember { mutableStateOf("") }
    val term = search.trim()
    val shown = rows.filter { it.name.contains(term, ignoreCase = true) || it.template.contains(term, ignoreCase = true) }
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Text(title, Modifier.padding(horizontal = 16.dp).semantics { heading() }, style = CoderTheme.type.heading)
        SearchField(search, { search = it }, stringResource(R.string.default_schedule_search), Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        LazyColumn(contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
            if (shown.isEmpty()) item { Text(stringResource(R.string.default_schedule_no_match), style = CoderTheme.type.bodySmall) }
            items(shown, key = { it.id }) { row ->
                Box(Modifier.fillMaxWidth().clickable(role = Role.Button) { onPick(row) }.heightIn(min = 56.dp), contentAlignment = Alignment.CenterStart) {
                    Column {
                        Text(row.name, style = CoderTheme.type.body, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(row.template, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
                    }
                }
            }
        }
    }
}

// scheduleSummary (userWorkspaceSchedule.ts).
@Composable
private fun summaryText(schedule: DefaultSchedule): String {
    val time = startText(schedule.autostart)
    val days = daysText(schedule.autostart.days, TextStyle.FULL_STANDALONE)
    val stop = schedule.autostop.ttl?.let { durationText(it) }
    return when {
        time != null && stop != null -> stringResource(R.string.default_schedule_start_stop, time, days, stop)
        time != null -> stringResource(R.string.default_schedule_start, time, days)
        stop != null -> stringResource(R.string.default_schedule_stop, stop)
        else -> stringResource(R.string.default_schedule_none)
    }
}

// workspaceScheduleLabel (userWorkspaceSchedule.ts).
@Composable
private fun scheduleLabel(row: Workspace): String {
    val autostart = parseAutostart(row.autostartSchedule)
    val time = startText(autostart)
    val days = daysText(autostart.days, TextStyle.SHORT_STANDALONE)
    val stop = row.ttl?.let { durationText(it) }
    return when {
        time != null && stop != null -> stringResource(R.string.default_schedule_row_start_stop, time, days, stop)
        time != null -> stringResource(R.string.default_schedule_row_start, time, days)
        stop != null -> stringResource(R.string.default_schedule_row_stop, stop)
        else -> stringResource(R.string.default_schedule_row_none)
    }
}

// Null without autostart. The API allows more than one start a day.
@Composable
private fun startText(form: AutostartForm): String? =
    if (!form.on) null else form.time?.let { timeText(it) } ?: stringResource(R.string.default_schedule_times)

@Composable
private fun daysText(days: Set<DayOfWeek>, style: TextStyle): String {
    if (days.size == DayOfWeek.entries.size) return stringResource(R.string.default_schedule_every_day)
    val locale = LocalConfiguration.current.locales[0]
    return ListFormatter.getInstance(locale).format(dayRuns(days).map { run ->
        val first = run.start.getDisplayName(style, locale)
        if (run.start == run.endInclusive) first
        else stringResource(R.string.default_schedule_day_range, first, run.endInclusive.getDisplayName(style, locale))
    })
}
