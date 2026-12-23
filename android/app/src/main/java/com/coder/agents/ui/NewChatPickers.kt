package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization

private enum class ScopePicker { Organization, Project }

@Composable
internal fun NewChatPickers(
    organizations: List<Organization>,
    selected: Organization,
    projects: List<ChatProject>,
    projectId: String?,
    enabled: Boolean,
    removesAttachments: Boolean,
    onOrganization: ((String) -> Unit)?,
    onProject: ((String?) -> Unit)?,
    icon: @Composable (Organization) -> Unit = { IconTile(it.name, it.icon) },
) {
    var open by remember(selected.id, enabled) { mutableStateOf<ScopePicker?>(null) }
    var pending by remember(selected.id, enabled, organizations) { mutableStateOf<String?>(null) }
    val project = projects.find { it.id == projectId }
    val none = stringResource(R.string.new_chat_no_project)
    val name = project?.name ?: none
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        val pill = Modifier.weight(1f, fill = false)
        PickerPill(selected.name, stringResource(R.string.new_chat_org, selected.name), pill,
            enabled && onOrganization != null,
            onClick = { open = ScopePicker.Organization }) { icon(selected) }
        PickerPill(name, stringResource(R.string.new_chat_project, name), pill, enabled && onProject != null,
            onClick = { open = ScopePicker.Project }) { ProjectIcon(project) }
    }
    if (open == ScopePicker.Project && onProject != null) {
        val title = stringResource(R.string.projects_title)
        val options = remember(projects) { projects.associateBy { it.id } }
        AgentSheet(onDismissRequest = { open = null }, modifier = Modifier.semantics { paneTitle = title }) {
            ChoiceList(listOf("" to none) + projects.map { it.id to it.name }, project?.id.orEmpty(),
                R.string.new_chat_project_search, R.string.new_chat_project_empty,
                leading = { ProjectIcon(options[it]) }) { id ->
                open = null
                onProject(id.ifEmpty { null })
            }
        }
    }
    if (open == ScopePicker.Organization) {
        val title = stringResource(R.string.new_chat_org_search)
        val options = remember(organizations) { organizations.associateBy { it.id } }
        AgentSheet(onDismissRequest = { open = null }, modifier = Modifier.semantics { paneTitle = title }) {
            ChoiceList(options.values.map { it.id to it.name }, selected.id, R.string.new_chat_org_search,
                R.string.new_chat_org_empty, aliases = options.mapValues { it.value.slug },
                leading = { icon(options.getValue(it)) }) { id ->
                open = null
                if (id != selected.id) {
                    if (removesAttachments) pending = id else onOrganization?.invoke(id)
                }
            }
        }
    }
    pending?.let { id ->
        AlertDialog(onDismissRequest = { pending = null },
            title = { Text(stringResource(R.string.new_chat_org_change)) },
            text = { Text(stringResource(R.string.new_chat_org_attachments)) },
            confirmButton = { TextButton(onClick = { pending = null; onOrganization?.invoke(id) }) {
                Text(stringResource(R.string.new_chat_org_continue))
            } },
            dismissButton = { TextButton(onClick = { pending = null }) { Text(stringResource(android.R.string.cancel)) } })
    }
}

@Composable
private fun ProjectIcon(project: ChatProject?) {
    if (project == null) Icon(painterResource(R.drawable.ic_folder), null, Modifier.size(20.dp),
        tint = CoderTheme.colors.contentSecondary)
    else ProjectTile(project)
}

@Composable
internal fun McpPill(picker: McpPicker, enabled: Boolean) {
    val title = stringResource(R.string.pinned_mcp)
    val label = if (picker.active == 0) title else stringResource(R.string.new_chat_mcp_active, picker.active)
    PickerPill(title.takeIf { picker.active == 0 }, label, Modifier.padding(start = 12.dp, end = 12.dp, bottom = 4.dp), enabled, picker.open) {
        if (picker.active > 0) McpIcons(picker.servers)
        else Icon(painterResource(R.drawable.ic_plug), null, Modifier.size(18.dp), tint = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun PickerPill(
    text: String?,
    description: String,
    modifier: Modifier,
    enabled: Boolean,
    onClick: () -> Unit,
    icon: @Composable () -> Unit,
) {
    val colors = CoderTheme.colors
    OutlinedButton(onClick = onClick, enabled = enabled, modifier = modifier,
        shape = CircleShape, border = BorderStroke(1.dp, colors.borderDefault),
        colors = ButtonDefaults.outlinedButtonColors(containerColor = colors.surfaceSecondary, contentColor = colors.contentPrimary),
        contentPadding = PaddingValues(start = 8.dp, end = 10.dp, top = 6.dp, bottom = 6.dp)) {
        if (text == null) Box(Modifier.semantics { contentDescription = description }) { icon() }
        else {
            icon()
            Spacer(Modifier.width(6.dp))
            Text(text, Modifier.weight(1f, fill = false).clearAndSetSemantics { contentDescription = description },
                style = CoderTheme.type.listSupporting, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(4.dp))
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(14.dp).disclosure(expanded = true),
            tint = colors.contentSecondary)
    }
}
