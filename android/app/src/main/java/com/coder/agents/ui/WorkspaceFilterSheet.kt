package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.WorkspaceFilterChoices
import com.coder.agents.workspaces.WorkspaceFilterTemplate
import com.coder.agents.workspaces.WorkspaceQuery
import com.coder.agents.workspaces.workspaceStatuses

// The workspace filter fields as a sheet (docs/10 screen 20, docs/08 section
// 1.1), with the chat filter sheet's components. Every change applies at once,
// as the web's filter menu does not close on select.

@Composable
internal fun WorkspaceFilterSheet(
    query: WorkspaceQuery,
    choices: WorkspaceFilterChoices?,
    count: Int?,
    countLoading: Boolean,
    apply: (WorkspaceQuery) -> Unit,
    // Null while the query already is the default.
    reset: (() -> Unit)?,
    dismiss: () -> Unit,
) {
    val title = stringResource(R.string.ws_filter)
    AgentSheet(onDismissRequest = dismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { reset?.invoke() }, enabled = reset != null,
                    modifier = Modifier.heightIn(min = 48.dp)) {
                    Text(stringResource(R.string.ws_filter_reset))
                }
                Text(title, Modifier.weight(1f), style = CoderTheme.type.heading, textAlign = TextAlign.Center)
                TextButton(onClick = dismiss, modifier = Modifier.heightIn(min = 48.dp)) {
                    Text(stringResource(R.string.ws_filter_done))
                }
            }
            OwnerSection(query, choices, apply)
            if (query.owner != null) {
                SettingsGroup {
                    SwitchRow(stringResource(R.string.ws_filter_shared), query.shared) { on ->
                        apply(query.copy(shared = on))
                    }
                }
            }
            DetailSection(stringResource(R.string.ws_filter_status)) {
                workspaceStatuses.forEachIndexed { index, status ->
                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    StatusRow(query, status) { apply(query.copy(status = if (query.status == status) null else status)) }
                }
            }
            DetailSection(stringResource(R.string.ws_filter_more)) {
                TemplateRow(query, choices, apply)
                val organizations = choices?.templates
                    ?.map { it.organization to it.organizationLabel }?.distinctBy { it.first }.orEmpty()
                // Hidden with a single organization (docs/10 screen 20). A set
                // organization stays visible and clearable without its list.
                if (organizations.size > 1 || query.organization != null) {
                    ChoiceField(stringResource(R.string.ws_filter_organization),
                        listOf(null) + (organizations.map { it.first } + listOfNotNull(query.organization)).distinct(),
                        query.organization,
                        text = { name -> organizationLabel(name, organizations) },
                        placeholder = stringResource(R.string.ws_filter_any)) { apply(query.copy(organization = it)) }
                }
                SwitchRow(stringResource(R.string.ws_filter_outdated_only), query.outdated) { on ->
                    apply(query.withOutdated(on))
                }
                // Only with the entitlement (WorkspacesFilter.tsx:48-49). A set
                // dormant filter stays visible and clearable without it.
                if (choices?.dormant == true || query.dormant) {
                    HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    SwitchRow(stringResource(R.string.ws_filter_dormant_only), query.dormant) { on ->
                        apply(query.withDormant(on))
                    }
                }
            }
            Column(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                // The query exactly as the web's filter box shows it, and the
                // live count of the list request already running for it.
                Text(query.value.ifEmpty { stringResource(R.string.ws_filter_query_empty) },
                    style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
                    maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                CoderButton(countLabel(count, countLoading), onClick = dismiss)
            }
        }
    }
}

@Composable
private fun countLabel(count: Int?, countLoading: Boolean): String = when {
    count != null -> pluralStringResource(R.plurals.ws_filter_show, count, count)
    countLoading -> stringResource(R.string.ws_filter_show_loading)
    else -> stringResource(R.string.ws_filter_show)
}

@Composable
private fun OwnerSection(query: WorkspaceQuery, choices: WorkspaceFilterChoices?, apply: (WorkspaceQuery) -> Unit) {
    DetailSection(stringResource(R.string.ws_filter_owner)) {
        Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AgentChip(stringResource(R.string.ws_filter_me), query.owner != null, onClick = { apply(query.copy(owner = "me")) })
            // Users who may not list others only get themselves
            // (WorkspacesFilter.tsx canListUsers).
            if (choices?.everyone == true) {
                AgentChip(stringResource(R.string.ws_filter_everyone), query.owner == null,
                    onClick = { apply(query.copy(owner = null)) })
            }
        }
    }
}

@Composable
private fun ColumnScope.TemplateRow(query: WorkspaceQuery, choices: WorkspaceFilterChoices?,
    apply: (WorkspaceQuery) -> Unit) {
    val templates = choices?.templates
    // The row can hide while its one option would still narrow the results
    // (WorkspacesFilter.tsx hideWhenSingleOption). Without a loaded list a set
    // template stays visible and clearable.
    val names = (templates?.map { it.name } ?: emptyList()) + listOfNotNull(query.template)
    if (templates != null || query.template != null) {
        ChoiceField(stringResource(R.string.ws_filter_template), listOf(null) + names.distinct(), query.template,
            text = { name -> templateLabel(name, templates) },
            placeholder = stringResource(R.string.ws_filter_any)) { apply(query.copy(template = it)) }
    }
}

@Composable
private fun templateLabel(name: String?, templates: List<WorkspaceFilterTemplate>?): String {
    if (name == null) return stringResource(R.string.ws_filter_any)
    return templates?.firstOrNull { it.name == name }?.label ?: name
}

@Composable
private fun organizationLabel(name: String?, organizations: List<Pair<String, String>>): String {
    if (name == null) return stringResource(R.string.ws_filter_any)
    return organizations.firstOrNull { it.first == name }?.second ?: name
}

@Composable
private fun StatusRow(query: WorkspaceQuery, status: String, onSelect: () -> Unit) {
    val selected = query.status == status
    val (dot, ring) = statusDot(status)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 4.dp)
        .selectable(selected, role = Role.RadioButton, onClick = onSelect),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(16.dp).background(ring, CircleShape), contentAlignment = Alignment.Center) {
            Box(Modifier.size(10.dp).background(dot, CircleShape))
        }
        Text(statusLabel(status), Modifier.weight(1f), style = CoderTheme.type.listTitle,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp))
    }
}

@Composable
private fun statusLabel(status: String): String = stringResource(when (status) {
    "running" -> R.string.conversation_running
    "stopped" -> R.string.workspace_status_stopped
    "failed" -> R.string.workspace_status_failed
    else -> R.string.workspace_status_pending
})

// The status indicator's variants (WorkspaceStatusBadge.swift dotVariants).
@Composable
private fun statusDot(status: String): Pair<Color, Color> {
    val colors = CoderTheme.colors
    return when (status) {
        "running" -> colors.contentSuccess to colors.badgeGreenSurface
        "pending" -> colors.badgeSkyContent to colors.badgeSkySurface
        "failed" -> colors.contentDestructive to colors.badgeRedSurface
        else -> colors.contentSecondary to colors.surfaceTertiary
    }
}

@Composable
private fun SwitchRow(name: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically) {
        Text(name, Modifier.weight(1f), style = CoderTheme.type.listTitle)
        Switch(checked, onCheckedChange = null, colors = coderSwitchColors())
    }
}
