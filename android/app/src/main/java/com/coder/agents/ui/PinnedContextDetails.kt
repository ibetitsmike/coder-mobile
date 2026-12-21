package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.Compaction
import com.coder.agents.conversation.ContextRefresh
import com.coder.agents.conversation.ContextResource
import com.coder.agents.conversation.PinnedContext
import com.coder.agents.ui.theme.CoderTheme
import java.text.NumberFormat
import java.util.Locale

@Composable
internal fun compactionLabel(compaction: Compaction): String {
    val percent = compaction.percent
    return if (percent == null) stringResource(R.string.pinned_off_missing) else {
        val resource = when {
            compaction.organization -> R.string.pinned_at_override
            compaction.unavailable -> R.string.pinned_at_missing
            else -> R.string.pinned_at
        }
        val format = NumberFormat.getNumberInstance(Locale.US).apply { maximumFractionDigits = 1 }
        stringResource(resource, format.format(percent))
    }
}

@Composable
internal fun PinnedContextDetails(
    compaction: Compaction?,
    context: PinnedContext?,
    refresh: ContextRefresh,
    onRefresh: (() -> Unit)?,
    onManageServers: (() -> Unit)?,
) {
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    if (compaction != null) {
        Text(compactionLabel(compaction), style = type.bodySmall, color = colors.contentSecondary)
    }
    if (context == null) return
    val resources = context.resources
    if (resources.any { it.status != "ok" }) {
        Text(stringResource(R.string.pinned_issues), style = type.bodySmall, color = colors.contentWarning)
    }
    val groups = remember(resources) { resources.groupBy { it.kind } }
    DirectoryGroup(R.string.pinned_files, groups["instruction_file"].orEmpty(), R.string.pinned_file_issue)
    DirectoryGroup(R.string.pinned_skills, groups["skill"].orEmpty(), R.string.pinned_skill_issue)
    McpGroup(groups["mcp_config"].orEmpty(), groups["mcp_server"].orEmpty(), onManageServers)
    DirectoryGroup(R.string.pinned_acp, groups["acp_harness"].orEmpty(), R.string.pinned_harness_issue)
    if (context.dirty || context.error != null) {
        val error = context.error != null
        Text(stringResource(if (error) R.string.pinned_error else R.string.pinned_changed), style = type.heading,
            color = if (error) colors.contentDestructive else colors.contentWarning)
        Text(context.error ?: stringResource(R.string.pinned_changed_detail), style = type.bodySmall)
        if (onRefresh != null) TextButton(onRefresh, enabled = refresh != ContextRefresh.Refreshing) {
            Text(stringResource(R.string.pinned_refresh))
        }
    }
}

@Composable
private fun ContextGroup(title: Int, detail: String, content: @Composable () -> Unit) {
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    var expanded by remember(title) { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { expanded = !expanded },
        verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(18.dp).disclosure(expanded))
        Text(stringResource(title), Modifier.weight(1f), style = type.bodySmall)
        Text(detail, Modifier.weight(1f, fill = false), style = type.caption, color = colors.contentSecondary)
    }
    if (expanded) content()
}

@Composable
private fun DirectoryGroup(title: Int, rows: List<ContextResource>, issueLabel: Int) {
    if (rows.isEmpty()) return
    val (items, issues) = rows.partition { it.status == "ok" }
    val count = if (title == R.string.pinned_files) R.plurals.pinned_file_count else R.plurals.pinned_available
    ContextGroup(title, pluralStringResource(count, items.size, items.size)) {
        val type = CoderTheme.type
        for ((directory, children) in items.groupBy { it.directory }) {
            if (directory.isNotEmpty()) Text(directory, style = type.mono, color = CoderTheme.colors.contentSecondary)
            Column(Modifier.padding(start = if (directory.isEmpty()) 0.dp else 18.dp, bottom = 8.dp)) {
                for (row in children) {
                    Text(if (row.kind == "instruction_file") row.issueName else row.name, style = type.mono)
                    row.description?.let { Text(it, style = type.bodySmall) }
                }
            }
        }
        ContextIssues(issues, issueLabel)
    }
}

@Composable
private fun ContextIssues(issues: List<ContextResource>, label: Int) {
    if (issues.isEmpty()) return
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Text(stringResource(R.string.pinned_issue_title), style = type.bodySmall, color = colors.contentWarning)
    for (row in issues) {
        Column(Modifier.padding(start = 18.dp, bottom = 8.dp)) {
            Text(stringResource(label, row.issueName, row.status), style = type.bodySmall)
            if (row.source != row.issueName && row.source.isNotBlank()) {
                Text(row.source, style = type.mono, color = colors.contentSecondary)
            }
            if (!row.error.isNullOrBlank()) Text(row.error, style = type.caption, color = colors.contentWarning)
        }
    }
}

@Composable
private fun McpGroup(configs: List<ContextResource>, servers: List<ContextResource>, onManageServers: (() -> Unit)?) {
    if (configs.isEmpty() && servers.isEmpty()) return
    val failed = servers.filter { it.status != "ok" }
    val detail = pluralStringResource(R.plurals.pinned_connected, servers.size, servers.size - failed.size, servers.size)
    ContextGroup(R.string.pinned_mcp, detail) {
        val type = CoderTheme.type
        val colors = CoderTheme.colors
        for (config in configs) {
            if (config.status == "ok") Text(config.source, style = type.mono)
        }
        for (server in servers) {
            Column(Modifier.padding(start = 18.dp, bottom = 8.dp)) {
                Text(server.source, style = type.mono)
                if (server.status != "ok") {
                    Text(stringResource(R.string.mcp_not_connected), style = type.caption, color = colors.contentWarning)
                } else {
                    for ((name, description) in server.tools) {
                        Text(name, style = type.mono)
                        if (!description.isNullOrBlank()) Text(description, style = type.caption, color = colors.contentSecondary)
                    }
                }
            }
        }
        ContextIssues(configs.filter { it.status != "ok" }, R.string.pinned_config_issue)
        if (failed.isNotEmpty()) {
            Text(pluralStringResource(R.plurals.pinned_servers_down, failed.size, failed.size),
                style = type.bodySmall, color = colors.contentWarning)
            Text(failed.joinToString { it.issueName }, style = type.bodySmall)
            if (onManageServers != null) TextButton(onManageServers, modifier = Modifier.heightIn(min = 48.dp)) {
                Text(stringResource(R.string.pinned_manage_servers))
            }
        }
    }
}
