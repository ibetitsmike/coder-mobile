package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.automations.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.validResourceId
import java.time.Instant
import kotlinx.coroutines.launch

@Composable
internal fun AutomationScreen(
    page: AutomationPage,
    session: Session,
    viewer: String,
    onBack: () -> Unit,
    onChat: (String) -> Unit = {},
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val online by session.online.collectAsState()
    val automation = page.automation
    val failure = page.failure
    LaunchedEffect(page) { lifecycle.repeatOnStart { page.poll() } }
    BackHandler(onBack = onBack)
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            Text(automation?.name ?: stringResource(R.string.automations_title),
                Modifier.weight(1f).semantics { heading() }, style = type.heading, maxLines = 2,
                overflow = TextOverflow.Ellipsis)
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when {
                page.gone -> Text(stringResource(R.string.automations_deleted), Modifier.padding(vertical = 48.dp),
                    style = type.body, color = colors.contentSecondary)
                page.unavailable -> Text(stringResource(R.string.automations_unavailable), Modifier.padding(vertical = 48.dp),
                    style = type.body, color = colors.contentSecondary)
                else -> {
                    if (!online) {
                        AutomationError(stringResource(R.string.offline)) { scope.launch { page.retry() } }
                    } else if (failure != null) {
                        val organization = page.organizations.firstOrNull { it.id == page.ref.organization }
                        val message = if (failure.deploymentUnreachable) {
                            stringResource(R.string.unreachable, session.account.host)
                        } else if (page.organizations.size == 1) {
                            stringResource(R.string.automations_load_failed)
                        } else stringResource(R.string.automations_load_failed_for,
                            organization?.name ?: page.ref.organization)
                        AutomationError(message) { scope.launch { page.retry() } }
                    }
                    if (automation == null) {
                        if (online && failure == null) {
                            Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                                CoderSpinner()
                            }
                        }
                    } else {
                        val now = Instant.now()
                        AutomationScheduleSection(automation, now)
                        if (automation.enabled && automation.kind == AutomationKind.Schedule && automation.nextRuns.size > 1) {
                            AutomationNextRunsSection(automation, now)
                        }
                        AutomationLastRunSection(automation, now, onChat)
                        AutomationTargetSection(automation, page, onChat)
                        DetailSection(stringResource(R.string.automations_prompt)) {
                            SelectionContainer(Modifier.fillMaxWidth()) {
                                Text(automation.prompt, style = type.body)
                            }
                        }
                        if (automation.ownerId != viewer) {
                            val ownerName = automation.ownerName ?: automation.ownerId
                            DetailSection(stringResource(R.string.automations_owner_label)) {
                                Fact(stringResource(R.string.automations_owner_label), ownerName, icon = {
                                    Avatar(ownerName, automation.ownerAvatar, 20.dp)
                                })
                            }
                        }
                        if (page.organizations.size > 1) {
                            val organization = page.organizations.firstOrNull { it.id == automation.organizationId }
                            DetailSection(stringResource(R.string.automations_organization_label)) {
                                Fact(stringResource(R.string.automations_organization_label),
                                    organization?.name ?: automation.organizationId)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun AutomationScheduleSection(automation: Automation, now: Instant) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val title = if (automation.kind == AutomationKind.Event) R.string.automations_event
    else R.string.automations_schedule
    val detailColor = if (automation.detail() == AutomationDetail.Paused || automation.detail() == AutomationDetail.Ended) {
        colors.contentWarning
    } else colors.contentSecondary
    DetailSection(stringResource(title)) {
        when (automation.kind) {
            AutomationKind.Schedule -> {
                val words = AutomationScheduleText(automation)
                Text(words, style = type.listTitle)
                automation.cron?.takeIf { it.isNotBlank() && it != words }?.let {
                    Text(it, Modifier.padding(top = 4.dp), style = type.mono, color = colors.contentSecondary)
                }
                automation.zone?.takeIf { it.isNotBlank() }?.let {
                    Text(it, Modifier.padding(top = 4.dp), style = type.bodySmall, color = colors.contentSecondary)
                }
                AutomationDetailText(automation, now)?.let {
                    Text(it, Modifier.padding(top = 4.dp), style = type.bodySmall, color = detailColor)
                }
            }
            AutomationKind.Event -> {
                Text(automation.eventName?.takeIf { it.isNotBlank() }
                    ?: stringResource(R.string.automations_mcp_event), style = type.listTitle)
                AutomationDetailText(automation, now)?.let {
                    Text(it, Modifier.padding(top = 4.dp), style = type.bodySmall, color = detailColor)
                }
            }
            AutomationKind.Unknown -> Text(stringResource(R.string.automations_unknown_kind), style = type.body)
        }
    }
}

@Composable
private fun AutomationNextRunsSection(automation: Automation, now: Instant) {
    val colors = CoderTheme.colors
    DetailSection(stringResource(R.string.automations_next_runs)) {
        automation.nextRuns.forEachIndexed { index, at ->
            if (index > 0) HorizontalDivider(Modifier.padding(vertical = 4.dp),
                thickness = androidx.compose.ui.unit.Dp.Hairline, color = colors.borderDefault)
            Text(AutomationNextRunText(automation, at, now), Modifier.fillMaxWidth().padding(vertical = 8.dp),
                style = CoderTheme.type.bodySmall)
        }
    }
}

@Composable
private fun AutomationLastRunSection(automation: Automation, now: Instant, onChat: (String) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val run = automation.lastRun
    DetailSection(stringResource(R.string.automations_last_run)) {
        if (run == null) {
            Text(stringResource(R.string.automations_no_runs), Modifier.padding(vertical = 8.dp), style = type.body)
        } else {
            val outcome = AutomationOutcomeText(run)
            val runLine = run.at?.let {
                stringResource(R.string.automations_run_time, outcome, AutomationDateText(automation, it, now))
            } ?: outcome
            val runColor = when (run.runOutcome) {
                RunOutcome.Accepted -> colors.contentSuccess
                RunOutcome.Failed -> colors.contentDestructive
                RunOutcome.Skipped -> colors.contentWarning
                else -> colors.contentSecondary
            }
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                automationRunIcon(run.runOutcome)?.let {
                    Icon(painterResource(it), null, Modifier.size(16.dp), tint = runColor)
                }
                Text(runLine, Modifier.weight(1f), style = type.bodySmall, color = runColor)
            }
            AutomationReasonText(run.reason)?.let {
                Text(it, Modifier.padding(bottom = 8.dp), style = type.bodySmall, color = colors.contentSecondary)
            }
            run.chatId?.let { id ->
                val open: (() -> Unit)? = if (validResourceId(id)) ({ onChat(id) }) else null
                DetailLink(stringResource(R.string.automations_open_chat), open,
                    icon = { DetailIcon(R.drawable.ic_chat_list) }) {
                    DetailIcon(R.drawable.ic_conversation_chevron)
                }
            }
        }
    }
}

@Composable
private fun AutomationNamedText(named: Named?): String? = when (named) {
    is Named.Name -> named.text
    Named.Missing -> stringResource(R.string.automations_not_available)
    null -> null
}

@Composable
private fun AutomationTargetSection(automation: Automation, page: AutomationPage, onChat: (String) -> Unit) {
    val type = CoderTheme.type
    DetailSection(stringResource(R.string.automations_target)) {
        when (val target = automation.target) {
            is AutomationTarget.NewChat -> {
                Text(stringResource(R.string.automations_new_chat), Modifier.padding(vertical = 8.dp), style = type.listTitle)
                Fact(stringResource(R.string.automations_model), AutomationNamedText(page.model).orEmpty())
                val resolvedProject = AutomationNamedText(page.project)
                val project = if (target.project == null) stringResource(R.string.automations_none) else resolvedProject.orEmpty()
                Fact(stringResource(R.string.automations_project), project)
            }
            is AutomationTarget.ExistingChat -> {
                if (!target.readable) {
                    Text(stringResource(R.string.automations_cannot_see_chat), Modifier.padding(vertical = 8.dp),
                        style = type.body, color = CoderTheme.colors.contentSecondary)
                } else {
                    val open: (() -> Unit)? = target.id?.takeIf(::validResourceId)?.let { id -> ({ onChat(id) }) }
                    DetailLink(target.title, open, icon = { DetailIcon(R.drawable.ic_chat_list) }) {
                        DetailIcon(R.drawable.ic_conversation_chevron)
                    }
                    if (target.archived) Text(stringResource(R.string.automations_archived),
                        Modifier.padding(vertical = 8.dp), style = type.bodySmall,
                        color = CoderTheme.colors.contentSecondary)
                }
            }
            AutomationTarget.Unknown -> Text(stringResource(R.string.automations_unknown_target),
                Modifier.padding(vertical = 8.dp), style = type.body)
        }
    }
}
