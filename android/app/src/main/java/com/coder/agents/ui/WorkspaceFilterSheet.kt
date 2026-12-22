package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.WorkspaceFilterChoices
import com.coder.agents.workspaces.WorkspaceQuery
import com.coder.agents.workspaces.workspaceStatuses

// The workspace filters (docs/10 screen 20, docs/08 section 1.1). Every change
// applies at once, as on the web. A filter that is set stays visible, so it can
// be cleared even when its choices did not load.
@Composable
internal fun WorkspaceFilterSheet(
    query: WorkspaceQuery,
    choices: WorkspaceFilterChoices,
    count: Int?,
    loading: Boolean,
    apply: (WorkspaceQuery) -> Unit,
    // Null while there is nothing to reset.
    reset: (() -> Unit)?,
    dismiss: () -> Unit,
) {
    val title = stringResource(R.string.ws_filter)
    // On a short screen or with large text a pinned footer leaves no room for the filters.
    val density = LocalDensity.current
    val height = with(density) { LocalWindowInfo.current.containerSize.height.toDp() }
    val pinned = density.fontScale < 1.5f && height >= 480.dp
    AgentSheet(onDismissRequest = dismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
                TextButton(onClick = { reset?.invoke() }, enabled = reset != null) { Text(stringResource(R.string.ws_filter_reset)) }
            }
            Text(title, Modifier.semantics { heading() }, style = CoderTheme.type.heading)
            Box(Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                TextButton(onClick = dismiss) { Text(stringResource(R.string.ws_filter_done)) }
            }
        }
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            OwnerSection(query, choices.everyone == true || query.owner == null, apply)
            DetailSection(stringResource(R.string.ws_filter_status)) {
                workspaceStatuses.forEachIndexed { index, status ->
                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    StatusRow(status, query.status == status) { apply(query.copy(status = if (query.status == status) null else status)) }
                }
            }
            MoreSection(query, choices, apply)
            if (!pinned) Footer(query, count, loading, dismiss)
        }
        if (pinned) {
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            Footer(query, count, loading, dismiss, Modifier.padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 16.dp))
        }
    }
}

// The query as the web's filter box shows it, and the count of the list
// request that already runs for it.
@Composable
private fun Footer(query: WorkspaceQuery, count: Int?, loading: Boolean, dismiss: () -> Unit, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(query.value.ifEmpty { stringResource(R.string.ws_filter_query_empty) },
            style = CoderTheme.type.mono, color = CoderTheme.colors.contentSecondary,
            maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
        CoderButton(when {
            count != null -> pluralStringResource(R.plurals.ws_filter_show, count, count)
            loading -> stringResource(R.string.ws_filter_show_loading)
            else -> stringResource(R.string.ws_filter_show)
        }, onClick = dismiss)
    }
}

@Composable
private fun OwnerSection(query: WorkspaceQuery, everyone: Boolean, apply: (WorkspaceQuery) -> Unit) {
    DetailSection(stringResource(R.string.ws_filter_owner)) {
        Row(Modifier.padding(vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AgentChip(stringResource(R.string.ws_filter_me), query.owner != null, onClick = { apply(query.copy(owner = "me")) })
            if (everyone) AgentChip(stringResource(R.string.ws_filter_everyone), query.owner == null,
                onClick = { apply(query.copy(owner = null)) })
        }
        if (query.owner != null) {
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            SwitchRow(stringResource(R.string.ws_filter_shared), query.shared) { apply(query.copy(shared = it)) }
        }
    }
}

@Composable
private fun MoreSection(query: WorkspaceQuery, choices: WorkspaceFilterChoices, apply: (WorkspaceQuery) -> Unit) {
    val templates = choices.templates.orEmpty().map { it.name to it.label }.distinctBy { it.first }
    DetailSection(stringResource(R.string.ws_filter_more)) {
        NameRow(R.string.ws_filter_template, templates, query.template) { apply(query.copy(template = it)) }
        NameRow(R.string.ws_filter_organization, choices.organizations, query.organization) { apply(query.copy(organization = it)) }
        SwitchRow(stringResource(R.string.ws_filter_outdated_only), query.outdated) { apply(query.withOutdated(it)) }
        if (choices.dormant == true || query.dormant) {
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            SwitchRow(stringResource(R.string.ws_filter_dormant_only), query.dormant) { apply(query.withDormant(it)) }
        }
    }
}

// Names with their labels. A single name filters nothing, so the row hides.
@Composable
private fun NameRow(label: Int, names: List<Pair<String, String>>, current: String?, onSelect: (String?) -> Unit) {
    if (names.size < 2 && current == null) return
    var open by remember { mutableStateOf(false) }
    val any = stringResource(R.string.ws_filter_any)
    fun title(name: String?) = if (name == null) any else names.firstOrNull { it.first == name }?.second ?: name
    val secondary = CoderTheme.colors.contentSecondary
    Box {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.DropdownList) { open = true },
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(label), style = CoderTheme.type.listTitle)
            Text(title(current), Modifier.weight(1f), style = CoderTheme.type.body, color = secondary,
                textAlign = TextAlign.End, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Icon(painterResource(R.drawable.ic_chevrons_up_down), null, Modifier.size(16.dp), tint = secondary)
        }
        Box(Modifier.align(Alignment.BottomEnd)) {
            AgentMenu(open, { open = false }) {
                for (name in listOf(null) + (names.map { it.first } + listOfNotNull(current)).distinct()) DropdownMenuItem(
                    { Text(title(name), style = CoderTheme.type.body) }, { open = false; onSelect(name) },
                    Modifier.semantics { selected = name == current },
                    trailingIcon = { if (name == current) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp)) })
            }
        }
    }
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
}

@Composable
private fun StatusRow(status: String, selected: Boolean, onSelect: () -> Unit) {
    val (dot, ring) = statusDot(status)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .selectable(selected, onClick = onSelect),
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
