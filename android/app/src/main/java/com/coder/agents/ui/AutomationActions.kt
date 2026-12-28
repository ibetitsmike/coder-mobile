package com.coder.agents.ui

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.automations.Act
import com.coder.agents.automations.ActResult
import com.coder.agents.automations.ActReport
import com.coder.agents.automations.Automation
import com.coder.agents.automations.AutomationAccess
import com.coder.agents.automations.AutomationActs
import com.coder.agents.automations.AutomationEditor
import com.coder.agents.automations.AutomationKind
import com.coder.agents.automations.AutomationRef
import com.coder.agents.automations.AutomationTarget
import com.coder.agents.automations.FormField
import com.coder.agents.automations.RunBlock
import com.coder.agents.automations.RunOutcome
import com.coder.agents.automations.actions
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.validResourceId
import java.time.Instant

internal data class AutomationReportText(
    val resource: Int,
    val args: List<Any> = emptyList(),
    val prefix: String? = null,
    val secondary: AutomationReportText? = null,
)

internal data class AutomationActionState(
    val act: Act,
    val enabled: Boolean,
    val reason: Int?,
)

internal data class AutomationEditState(
    val enabled: Boolean,
    val reason: Int?,
)

internal enum class AutomationEditDecision { Open, Discard, Saving }

internal fun automationEditDecision(
    formOpen: Boolean,
    formChanged: Boolean,
    formSaving: Boolean,
): AutomationEditDecision = when {
    !formOpen -> AutomationEditDecision.Open
    formSaving -> AutomationEditDecision.Saving
    formChanged -> AutomationEditDecision.Discard
    else -> AutomationEditDecision.Open
}

internal data class AutomationSheetState(
    val ref: AutomationRef? = null,
    val question: Act? = null,
)

internal val automationSheetStateSaver = Saver<AutomationSheetState, ArrayList<String?>>(
    save = { state ->
        arrayListOf(state.ref?.organization, state.ref?.id, state.question?.name)
    },
    restore = { saved ->
        val ref = saved.getOrNull(0)?.let { organization ->
            saved.getOrNull(1)?.let { id -> AutomationRef(organization, id) }
        }
        val question = saved.getOrNull(2)?.let { name ->
            runCatching { Act.valueOf(name) }.getOrNull()
        }
        AutomationSheetState(ref, if (ref == null) null else question)
    },
)

internal fun automationActionState(
    act: Act,
    automation: Automation,
    access: AutomationAccess?,
    viewer: String,
    online: Boolean,
    running: Boolean,
    accessFailed: Boolean,
): AutomationActionState {
    val permissions = actions(automation, access, viewer)
    val allowed = when (act) {
        Act.Run -> permissions.run == null
        Act.Pause, Act.Resume -> permissions.toggle
        Act.Delete -> permissions.delete
    }
    val reason = when {
        !online -> R.string.offline_action
        running -> R.string.automations_action_running
        access == null -> if (accessFailed) R.string.automations_permissions_failed
        else R.string.automations_permissions_checking
        !allowed -> when (act) {
            Act.Run -> when (permissions.run) {
                RunBlock.NotOwner -> if (automation.ownerId == viewer && access?.run == false) {
                    R.string.automations_action_no_permission
                } else R.string.automations_run_not_owner
                RunBlock.Event -> R.string.automations_run_event
                RunBlock.Paused -> R.string.automations_run_paused
                RunBlock.Unknown -> if (accessFailed) R.string.automations_permissions_failed
                else R.string.automations_permissions_checking
                null -> null
            }
            Act.Pause, Act.Resume, Act.Delete -> when {
                act == Act.Resume && automation.kind == AutomationKind.Unknown && access?.update == true ->
                    R.string.automations_resume_unknown_kind
                else -> R.string.automations_action_no_permission
            }
        }
        else -> null
    }
    return AutomationActionState(act, allowed && reason == null, reason)
}

internal fun automationEditState(
    automation: Automation,
    access: AutomationAccess?,
    viewer: String,
    online: Boolean,
    running: Boolean,
    accessFailed: Boolean,
    formSaving: Boolean = false,
): AutomationEditState {
    val allowed = actions(automation, access, viewer).edit
    val reason = when {
        formSaving -> R.string.automations_action_saving
        !online -> R.string.offline_action
        running -> R.string.automations_action_running
        access == null -> if (accessFailed) {
            R.string.automations_permissions_failed
        } else R.string.automations_permissions_checking
        !allowed && automation.ownerId != viewer -> R.string.automations_edit_not_owner
        !allowed && automation.kind == AutomationKind.Unknown && access?.update == true ->
            R.string.automations_resume_unknown_kind
        !allowed -> R.string.automations_action_no_permission
        else -> null
    }
    return AutomationEditState(allowed && reason == null, reason)
}

internal fun automationActionRows(
    automation: Automation,
    access: AutomationAccess?,
    viewer: String,
    online: Boolean,
    running: Boolean,
    accessFailed: Boolean,
): List<AutomationActionState> {
    val toggle = if (automation.enabled) Act.Pause else Act.Resume
    return listOf(Act.Run, toggle, Act.Delete).map { act ->
        automationActionState(act, automation, access, viewer, online, running, accessFailed)
    }
}

internal fun automationActLabel(act: Act): Int = when (act) {
    Act.Run -> R.string.automations_run_now
    Act.Pause -> R.string.automations_pause
    Act.Resume -> R.string.automations_resume
    Act.Delete -> R.string.automations_delete
}

internal fun automationActIcon(act: Act): Int = when (act) {
    Act.Run, Act.Resume -> R.drawable.ic_start
    Act.Pause -> R.drawable.ic_pause
    Act.Delete -> R.drawable.ic_trash
}

internal fun automationActRunningLabel(act: Act): Int = when (act) {
    Act.Pause -> R.string.automations_pausing
    Act.Resume -> R.string.automations_resuming
    Act.Run -> R.string.automations_running
    Act.Delete -> R.string.automations_deleting
}

internal fun automationReportText(
    result: ActResult,
    name: String,
    outcome: String = "",
    time: String? = null,
    reason: String? = null,
    showName: Boolean = false,
    fieldLabels: Map<FormField, String> = emptyMap(),
): AutomationReportText {
    val message = when (result) {
        is ActResult.Ran -> {
            val run = result.run
            when (run.runOutcome) {
                RunOutcome.Accepted -> AutomationReportText(R.string.automations_report_run_accepted)
                RunOutcome.Skipped -> if (reason.isNullOrBlank()) {
                    AutomationReportText(R.string.automations_report_run_skipped)
                } else {
                    AutomationReportText(R.string.automations_report_run_skipped_reason, listOf(reason.orEmpty()))
                }
                RunOutcome.Failed -> if (reason.isNullOrBlank()) {
                    AutomationReportText(R.string.automations_report_run_failed)
                } else {
                    AutomationReportText(R.string.automations_report_run_failed_reason, listOf(reason.orEmpty()))
                }
                RunOutcome.Other -> AutomationReportText(
                    R.string.automations_report_run_other,
                    listOf(outcome.ifBlank { run.outcome.replace('_', ' ') }),
                )
            }
        }
        is ActResult.SeenRun -> {
            val words = outcome.ifBlank { result.run.outcome.replace('_', ' ') }
            if (time.isNullOrBlank()) {
                AutomationReportText(R.string.automations_report_seen_run_without_time, listOf(words))
            } else {
                AutomationReportText(R.string.automations_report_seen_run, listOf(words, time.orEmpty()))
            }
        }
        ActResult.MayHaveRun -> AutomationReportText(R.string.automations_report_may_have_run)
        is ActResult.NotDone -> {
            val server = listOfNotNull(result.message?.ifBlank { null }, result.detail?.ifBlank { null })
                .joinToString(" ")
            if (server.isNotEmpty()) {
                AutomationReportText(R.string.automations_report_server_message, listOf(server))
            } else {
                val resource = when (result.act) {
                    Act.Run -> R.string.automations_report_not_done_run
                    Act.Pause -> R.string.automations_report_not_done_pause
                    Act.Resume -> R.string.automations_report_not_done_resume
                    Act.Delete -> R.string.automations_report_not_done_delete
                }
                AutomationReportText(resource, listOf(name))
            }
        }
        is ActResult.StillAs -> {
            val resource = when (result.act) {
                Act.Pause -> R.string.automations_report_still_as_pause
                Act.Resume -> R.string.automations_report_still_as_resume
                Act.Delete -> R.string.automations_report_still_as_delete
                Act.Run -> R.string.automations_report_unknown
            }
            AutomationReportText(resource, if (result.act == Act.Run) emptyList() else listOf(name))
        }
        is ActResult.Lost -> {
            val resource = when (result.act) {
                Act.Run -> R.string.automations_report_unknown
                Act.Pause -> R.string.automations_report_lost_pause
                Act.Resume -> R.string.automations_report_lost_resume
                Act.Delete -> R.string.automations_report_lost_delete
            }
            AutomationReportText(resource, if (result.act == Act.Run) emptyList() else listOf(name))
        }
        is ActResult.Did -> {
            val resource = if (result.act == Act.Delete) {
                R.string.automations_report_did_delete
            } else {
                R.string.automations_report_unknown
            }
            AutomationReportText(resource, if (result.act == Act.Delete) listOf(name) else emptyList())
        }
        is ActResult.SavedWithout -> {
            val fields = automationFormFieldOrder.filter { it in result.missing } +
                result.missing.filter { it !in automationFormFieldOrder }
            val missing = if (fields.isEmpty()) null else AutomationReportText(
                R.string.automations_report_not_saved,
                listOf(fields.joinToString(", ") { fieldLabels.getValue(it) }),
            )
            val paused = if (result.paused) {
                AutomationReportText(R.string.automations_report_paused_now, listOf(name))
            } else null
            when {
                missing != null && paused != null -> missing.copy(secondary = paused)
                missing != null -> missing
                paused != null -> paused
                else -> AutomationReportText(R.string.automations_report_unknown)
            }
        }
        ActResult.Gone -> AutomationReportText(R.string.automations_report_gone, listOf(name))
        ActResult.Unavailable -> AutomationReportText(R.string.automations_unavailable)
    }
    val addName = when (result) {
        is ActResult.Ran, is ActResult.SeenRun, ActResult.MayHaveRun, ActResult.Unavailable -> true
        is ActResult.NotDone -> message.resource == R.string.automations_report_server_message
        is ActResult.SavedWithout -> result.missing.isNotEmpty() && !result.paused
        else -> false
    }
    return if (showName && addName) message.copy(prefix = name) else message
}

internal enum class AutomationReportTone { Secondary, Warning, Destructive }

internal fun automationReportTone(result: ActResult): AutomationReportTone = when (result) {
    is ActResult.Ran -> when (result.run.runOutcome) {
        RunOutcome.Accepted -> AutomationReportTone.Secondary
        RunOutcome.Failed -> AutomationReportTone.Destructive
        RunOutcome.Skipped, RunOutcome.Other -> AutomationReportTone.Warning
    }
    is ActResult.NotDone -> AutomationReportTone.Destructive
    is ActResult.Did -> AutomationReportTone.Secondary
    else -> AutomationReportTone.Warning
}

internal fun automationReportIcon(result: ActResult): Int = when (result) {
    is ActResult.Ran -> when (result.run.runOutcome) {
        RunOutcome.Accepted -> R.drawable.ic_check
        RunOutcome.Skipped -> R.drawable.ic_minus
        RunOutcome.Failed -> R.drawable.ic_cross
        RunOutcome.Other -> R.drawable.ic_info
    }
    is ActResult.NotDone -> R.drawable.ic_cross
    is ActResult.Did -> R.drawable.ic_check
    else -> R.drawable.ic_warning
}

@Composable
internal fun AutomationSheet(
    state: AutomationSheetState,
    onStateChange: (AutomationSheetState) -> Unit,
    automation: Automation?,
    access: AutomationAccess?,
    accessFailure: Boolean,
    online: Boolean,
    acts: AutomationActs,
    viewer: String,
    onEdit: (Automation) -> Unit = {},
    form: AutomationEditor? = null,
) {
    var editAfterDiscard by remember(state.ref) { mutableStateOf<Automation?>(null) }
    val close = { onStateChange(AutomationSheetState()) }
    editAfterDiscard?.let { automation ->
        DiscardDialog(
            onDiscard = {
                onEdit(automation)
                editAfterDiscard = null
                close()
            },
            onKeep = {
                editAfterDiscard = null
                close()
            },
        )
    }
    val ref = state.ref ?: automation?.let { AutomationRef(it.organizationId, it.id) } ?: return
    val current = automation ?: return
    val currentState = state.copy(ref = ref)
    val running = acts.running[ref]
    val rows = automationActionRows(current, access, viewer, online, running != null, accessFailure)
    val edit = automationEditState(current, access, viewer, online, running != null, accessFailure,
        formSaving = form?.saving == true)

    fun choose(row: AutomationActionState) {
        if (!row.enabled) return
        when (row.act) {
            Act.Run, Act.Delete -> onStateChange(currentState.copy(question = row.act))
            Act.Pause, Act.Resume -> {
                acts.start(current, row.act)
                close()
            }
        }
    }

    AgentSheet(onDismissRequest = close, modifier = Modifier.semantics { paneTitle = current.name }) {
        Column(Modifier.fillMaxWidth().padding(bottom = 16.dp)) {
            Text(current.name, Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 16.dp),
                style = CoderTheme.type.heading, maxLines = 2, overflow = TextOverflow.Ellipsis)
            rows.forEachIndexed { index, row ->
                if (index == 1) {
                    ActionRow(
                        icon = R.drawable.ic_queue_edit,
                        label = R.string.automations_edit,
                        detail = edit.reason,
                        enabled = edit.enabled,
                        onClick = {
                            if (edit.enabled) {
                                when (automationEditDecision(
                                    formOpen = form != null,
                                    formChanged = form?.changed == true,
                                    formSaving = form?.saving == true,
                                )) {
                                    AutomationEditDecision.Open -> {
                                        onEdit(current)
                                        close()
                                    }
                                    AutomationEditDecision.Discard -> editAfterDiscard = current
                                    AutomationEditDecision.Saving -> Unit
                                }
                            }
                        },
                    )
                }
                if (row.act == Act.Delete) {
                    HorizontalDivider(Modifier.padding(horizontal = 24.dp), color = CoderTheme.colors.borderDefault)
                }
                ActionRow(
                    icon = automationActIcon(row.act),
                    label = automationActLabel(row.act),
                    detail = row.reason,
                    destructive = row.act == Act.Delete,
                    enabled = row.enabled,
                    onClick = { choose(row) },
                )
            }
        }
    }

    currentState.question?.let { question ->
        AutomationConfirmation(
            automation = current,
            act = question,
            state = currentState,
            onStateChange = onStateChange,
            access = access,
            accessFailure = accessFailure,
            online = online,
            acts = acts,
            viewer = viewer,
        )
    }
}

@Composable
private fun AutomationConfirmation(
    automation: Automation,
    act: Act,
    state: AutomationSheetState,
    onStateChange: (AutomationSheetState) -> Unit,
    access: AutomationAccess?,
    accessFailure: Boolean,
    online: Boolean,
    acts: AutomationActs,
    viewer: String,
) {
    require(act == Act.Run || act == Act.Delete)
    val ref = AutomationRef(automation.organizationId, automation.id)
    val running = acts.running[ref] != null
    val action = automationActionState(act, automation, access, viewer, online, running, accessFailure)
    val colors = CoderTheme.colors
    val dismiss = { onStateChange(state.copy(question = null)) }
    val confirm = {
        if (action.enabled) {
            acts.start(automation, act)
            onStateChange(AutomationSheetState())
        }
    }
    val title = if (act == Act.Run) R.string.automations_run_confirm_title
    else R.string.automations_delete_confirm_title

    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(stringResource(title, automation.name), style = CoderTheme.type.heading) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (act == Act.Run) {
                    val target = when (val value = automation.target) {
                        is AutomationTarget.NewChat -> stringResource(R.string.automations_run_new_chat)
                        is AutomationTarget.ExistingChat -> if (value.readable) {
                            stringResource(R.string.automations_run_existing_chat, value.title)
                        } else {
                            stringResource(R.string.automations_run_existing_chat_unknown)
                        }
                        AutomationTarget.Unknown -> stringResource(R.string.automations_run_unknown_target)
                    }
                    Text(target, style = CoderTheme.type.body)
                    if (ref in acts.unsureRuns) {
                        Text(stringResource(R.string.automations_run_may_have_run),
                            style = CoderTheme.type.bodySmall, color = colors.contentWarning)
                    }
                } else {
                    if (automation.ownerId != viewer) {
                        Text(stringResource(R.string.automations_delete_owner,
                            automation.ownerName ?: automation.ownerId), style = CoderTheme.type.body)
                    }
                    Text(stringResource(R.string.automations_delete_confirm), style = CoderTheme.type.body)
                }
                action.reason?.let {
                    Text(stringResource(it), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = confirm,
                enabled = action.enabled,
                colors = ButtonDefaults.textButtonColors(
                    contentColor = if (act == Act.Delete) colors.contentDestructive else colors.contentPrimary,
                ),
            ) {
                Text(stringResource(automationActLabel(act)))
            }
        },
        dismissButton = {
            TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) }
        },
    )
}

@Composable
private fun automationReportTime(automation: Automation?, at: Instant, now: Instant): String {
    if (automation != null) return automationDateText(automation, at, now)
    val context = LocalContext.current
    val locale = LocalConfiguration.current.locales[0]
    return automationDateLabel(
        at,
        now,
        null,
        locale,
        DateFormat.is24HourFormat(context),
        pattern = { DateFormat.getBestDateTimePattern(locale, it) },
    ) ?: stringResource(R.string.automations_date_unavailable)
}

@Composable
internal fun AutomationReport(
    report: ActReport,
    automation: Automation?,
    now: Instant,
    showName: Boolean,
    onChat: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val result = report.result
    val run = when (result) {
        is ActResult.Ran -> result.run
        is ActResult.SeenRun -> result.run
        else -> null
    }
    val outcome = run?.let {
        automationOutcomeLabel(
            it,
            stringResource(R.string.automations_accepted),
            stringResource(R.string.automations_skipped),
            stringResource(R.string.automations_failed),
            stringResource(R.string.automations_no_runs),
        )
    }.orEmpty()
    val time = run?.at?.let { automationReportTime(automation, it, now) }
    val reason = (result as? ActResult.Ran)?.let { automationReasonText(it.run.reason) }
    val fieldLabels = if (result is ActResult.SavedWithout) {
        FormField.entries.associateWith { field -> stringResource(automationFormFieldLabel(field)) }
    } else emptyMap()
    val message = automationReportText(result, report.name, outcome, time, reason, showName, fieldLabels)
    val text = stringResource(message.resource, *message.args.toTypedArray())
    val shownText = message.prefix?.let {
        stringResource(R.string.automations_report_named, it, text)
    } ?: text
    val secondaryText = message.secondary?.let { secondary ->
        val secondaryString = stringResource(secondary.resource, *secondary.args.toTypedArray())
        secondary.prefix?.let {
            stringResource(R.string.automations_report_named, it, secondaryString)
        } ?: secondaryString
    }
    val tone = when (automationReportTone(result)) {
        AutomationReportTone.Secondary -> colors.contentSecondary
        AutomationReportTone.Warning -> colors.contentWarning
        AutomationReportTone.Destructive -> colors.contentDestructive
    }
    val chatId = when (result) {
        is ActResult.Ran -> result.run.chatId
        is ActResult.SeenRun -> result.run.chatId
        else -> null
    }?.takeIf(::validResourceId)

    Row(
        Modifier.fillMaxWidth().background(colors.surfaceSecondary, RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(painterResource(automationReportIcon(result)), null, Modifier.size(18.dp), tint = tone)
        Column(Modifier.weight(1f)) {
            Text(shownText, Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                style = type.bodySmall, color = tone)
            secondaryText?.let {
                Text(it, Modifier.padding(top = 4.dp).semantics { liveRegion = LiveRegionMode.Polite },
                    style = type.bodySmall, color = tone)
            }
            chatId?.let { id ->
                TextButton(onClick = { onChat(id) }, contentPadding = PaddingValues(horizontal = 0.dp)) {
                    Text(stringResource(R.string.automations_open_chat), style = type.button)
                }
            }
        }
        TextButton(onClick = onDismiss, contentPadding = PaddingValues(horizontal = 4.dp)) {
            Text(stringResource(R.string.automations_dismiss), style = type.button)
        }
    }
}
