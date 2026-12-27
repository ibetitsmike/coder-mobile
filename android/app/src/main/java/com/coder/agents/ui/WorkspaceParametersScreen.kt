package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.fromHtml
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.*
import com.coder.agents.workspaces.BuildStatus

// WorkspaceParametersPageView.tsx: a form for a user who may update the
// workspace, else the values the latest build used (DECISIONS P26, P33).
@Composable
internal fun WorkspaceParametersPage(
    controller: WorkspaceController,
    form: ParametersForm,
    // The workspace as it is now; the form keeps the one it was opened for.
    row: Workspace,
    wide: Boolean,
    dashboard: (String?) -> Unit,
) {
    var discarding by rememberSaveable { mutableStateOf(false) }
    val editing = form.edited && form.submitting == null
    fun leave() { if (editing) discarding = true else controller.closeParameters() }
    val content: @Composable ColumnScope.() -> Unit = { ParametersContent(controller, form, row) { dashboard(form.version) } }
    if (wide) {
        val title = stringResource(R.string.parameters_title)
        AgentSheet(onDismissRequest = controller::closeParameters, modifier = Modifier.semantics { paneTitle = title },
            canHide = { !(form.edited && form.submitting == null) }) {
            BackHandler(onBack = ::leave)
            Row(Modifier.padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = ::leave) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
                Text(title, Modifier.semantics { heading() }, style = CoderTheme.type.heading)
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
        }
    } else {
        BackHandler(onBack = ::leave)
        SettingsPage(R.string.parameters_title, onBack = ::leave, content = content)
    }
    if (discarding) AlertDialog(
        onDismissRequest = { discarding = false },
        title = { Text(stringResource(R.string.parameters_discard_title), style = CoderTheme.type.heading) },
        text = { Text(stringResource(R.string.parameters_discard_message), style = CoderTheme.type.body) },
        confirmButton = { TextButton(onClick = controller::closeParameters) { Text(stringResource(R.string.parameters_discard)) } },
        dismissButton = { TextButton(onClick = { discarding = false }) { Text(stringResource(R.string.parameters_keep)) } },
    )
}

@Composable
private fun ColumnScope.ParametersContent(controller: WorkspaceController, form: ParametersForm, row: Workspace, dashboard: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val failure = form.failure
    if (failure != null) return WorkspaceError(failure, retry = form::load)
    if (!form.loaded) {
        return Box(Modifier.fillMaxWidth().height(96.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
    }
    val parameters = form.parameters
    form.versionName?.let {
        Text(stringResource(R.string.parameters_updating_to, it), style = type.body)
    }
    if (form.canUpdate && form.blocked) UpdateBlocked()
    val problem = form.submitFailure ?: form.evaluationFailure
    if (problem != null) {
        val fallback = if (form.submitFailure == null) stringResource(R.string.parameters_evaluate_failed)
            else stringResource(R.string.ws_action_failed, row.name)
        val extra = if (form.leftStopped) stringResource(R.string.parameters_left_stopped) else null
        FailureNote(problem, fallback, extra)
    }
    for (diagnostic in form.diagnostics) NoteCard(diagnosticColor(diagnostic)) { DiagnosticText(diagnostic) }
    if (parameters.isEmpty()) {
        Text(stringResource(R.string.parameters_empty), style = type.body, color = colors.contentSecondary)
    } else {
        Text(stringResource(R.string.parameters_header), style = type.bodySmall, color = colors.contentSecondary)
        // The web's canAcceptJobs: a build can start now.
        val enabled = form.canUpdate && form.submitting == null && !controller.busy(row.id) && row.canDelete && !row.dormant
        ParameterFields(form, parameters, enabled)
        if (parameters.any { !it.mutable }) BadgeHelp(R.string.parameters_immutable, R.string.parameters_immutable_help)
        if (parameters.any { it.ephemeral }) BadgeHelp(R.string.parameters_ephemeral, R.string.parameters_ephemeral_help)
        if (form.canUpdate) SubmitButton(controller, form, running = row.build.status == BuildStatus.Running, enabled)
    }
    if (!form.canUpdate || parameters.any { it.mutable && it.control == ParameterControl.ReadOnly }) SettingsGroup {
        DetailLink(stringResource(R.string.parameters_edit_dashboard), dashboard, icon = { DetailIcon(R.drawable.ic_external) }) {}
    }
}

@Composable
internal fun FailureNote(error: Exception, fallback: String, extra: String? = null) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    NoteCard(colors.contentDestructive) {
        val http = error as? HttpFailure
        Text(http?.apiMessage ?: fallback, style = type.bodySmall, color = colors.contentDestructive, fontWeight = FontWeight.Medium)
        val lines = listOfNotNull(http?.detail) + http?.fields?.values.orEmpty() + listOfNotNull(extra)
        for (line in lines) Text(line, style = type.bodySmall, color = colors.contentDestructive)
    }
}

@Composable
internal fun ParameterFields(
    form: ParameterValues,
    parameters: List<FormParameter>,
    enabled: Boolean,
    target: String? = null,
    position: BringIntoViewRequester? = null,
) {
    val colors = CoderTheme.colors
    // The app switcher's snapshot never holds a masked value.
    var revealed by remember(form) { mutableStateOf(emptySet<String>()) }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { revealed = emptySet() }
    if (revealed.isNotEmpty()) SecureWindow()
    SettingsGroup {
        parameters.forEachIndexed { index, parameter ->
            if (index > 0) HorizontalDivider(color = colors.borderDefault)
            key(parameter.name) {
                ParameterField(form, parameter, enabled && form.editable(parameter), parameter.name in revealed,
                    modifier = if (parameter.name == target && position != null)
                        Modifier.bringIntoViewRequester(position) else Modifier) {
                    revealed = if (parameter.name in revealed) revealed - parameter.name else revealed + parameter.name
                }
            }
        }
    }
}

@Composable
private fun SubmitButton(controller: WorkspaceController, form: ParametersForm, running: Boolean, enabled: Boolean) {
    var restarting by rememberSaveable { mutableStateOf(false) }
    Button(onClick = { if (running) restarting = true else controller.submitParameters(form, restart = false) },
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = enabled && form.canSubmit) {
        if (form.submitting != null) {
            CoderSpinner(size = 16.dp)
            Spacer(Modifier.width(8.dp))
        }
        Text(stringResource(when (form.submitting) {
            WorkspaceAction.Restart -> R.string.parameters_submit_stopping
            null -> if (running) R.string.parameters_submit_restart else R.string.parameters_submit_start
            else -> R.string.parameters_submit_starting
        }), style = CoderTheme.type.button)
    }
    if (restarting) AlertDialog(
        onDismissRequest = { restarting = false },
        title = { Text(stringResource(R.string.parameters_restart_title), style = CoderTheme.type.heading) },
        text = { Text(stringResource(R.string.parameters_restart_message), style = CoderTheme.type.body) },
        confirmButton = {
            TextButton(onClick = { restarting = false; controller.submitParameters(form, restart = true) }) {
                Text(stringResource(R.string.ws_restart))
            }
        },
        dismissButton = { TextButton(onClick = { restarting = false }) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
internal fun NoteCard(border: Color, content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = CoderTheme.colors.surfacePrimary,
        border = BorderStroke(1.dp, border.copy(alpha = 0.6f))) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp), content = content)
    }
}

// WorkspaceParametersPageView.tsx:167-197.
@Composable
private fun UpdateBlocked() {
    val colors = CoderTheme.colors
    NoteCard(colors.contentDestructive) {
        Text(stringResource(R.string.parameters_blocked_title), Modifier.semantics { heading() }, style = CoderTheme.type.listTitle)
        for (line in listOf(R.string.parameters_blocked_cause, R.string.parameters_blocked_required, R.string.parameters_blocked_options,
            R.string.parameters_blocked_logic, R.string.parameters_blocked_contact, R.string.parameters_blocked_defaults)) {
            Text(AnnotatedString.fromHtml(stringResource(line)), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
        }
    }
}

@Composable
private fun BadgeHelp(badge: Int, help: Int) {
    Text(stringResource(R.string.parameters_badge_help, stringResource(badge), stringResource(help)),
        style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
}

@Composable
internal fun diagnosticColor(diagnostic: ParameterDiagnostic) =
    if (diagnostic.error) CoderTheme.colors.contentDestructive else CoderTheme.colors.contentWarning

@Composable
internal fun DiagnosticText(diagnostic: ParameterDiagnostic) {
    val color = diagnosticColor(diagnostic)
    Column {
        Text(diagnostic.summary, style = CoderTheme.type.bodySmall, color = color, fontWeight = FontWeight.Medium)
        if (diagnostic.detail.isNotEmpty()) Text(diagnostic.detail, style = CoderTheme.type.bodySmall, color = color)
    }
}

// The dialogs an action ends in when its parameters need a decision
// (WorkspaceUpdateDialogs.tsx, WorkspaceErrorDialog.tsx, EphemeralParametersDialog.tsx).
@Composable
internal fun ParametersRequiredDialog(error: ParametersRequired, open: () -> Unit, dismiss: () -> Unit) {
    val type = CoderTheme.type
    AlertDialog(
        onDismissRequest = dismiss,
        title = {
            Text(stringResource(if (error.update) R.string.parameters_update_title else R.string.parameters_error_title), style = type.heading)
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (error.update) {
                    val count = error.refusal.validations
                    Text(pluralStringResource(R.plurals.parameters_update_message, count, count), style = type.body)
                    Text(stringResource(R.string.parameters_question), style = type.body)
                } else {
                    Text(error.refusal.apiMessage ?: stringResource(R.string.parameters_error_fallback), style = type.body)
                    for (problem in error.refusal.fields.values) Text(problem, style = type.bodySmall)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = open) {
                Text(stringResource(if (error.update) R.string.parameters_open else R.string.parameters_error_review))
            }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
internal fun EphemeralParametersDialog(error: EphemeralParameters, open: () -> Unit, proceed: () -> Unit, dismiss: () -> Unit) {
    val type = CoderTheme.type
    val count = error.parameters.size
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(stringResource(R.string.parameters_ephemeral_title), style = type.heading) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(pluralStringResource(R.plurals.parameters_ephemeral_message, count, count), style = type.body)
                for (parameter in error.parameters) Column(Modifier.padding(start = 16.dp)) {
                    Text(parameter.title, style = type.listTitle)
                    if (parameter.description.isNotEmpty()) Text(parameter.description, style = type.bodySmall)
                }
                Text(stringResource(R.string.parameters_question), style = type.body)
            }
        },
        confirmButton = { TextButton(onClick = open) { Text(stringResource(R.string.parameters_open)) } },
        dismissButton = { TextButton(onClick = proceed) { Text(stringResource(R.string.parameters_ephemeral_continue)) } },
    )
}
