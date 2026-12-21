package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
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
import com.coder.agents.conversation.Organization
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun OrganizationSelector(
    organizations: List<Organization>,
    selected: Organization?,
    enabled: Boolean,
    removesAttachments: Boolean,
    icon: @Composable (Organization) -> Unit = { IconTile(it.name, it.icon) },
    onSelect: (String) -> Unit,
) {
    if (selected == null || organizations.size < 2) return
    var open by remember(selected.id, enabled) { mutableStateOf(false) }
    var pending by remember(selected.id, enabled, organizations) { mutableStateOf<String?>(null) }
    val label = stringResource(R.string.new_chat_org, selected.name)
    TextButton(onClick = { open = true }, enabled = enabled,
        modifier = Modifier.padding(horizontal = 8.dp).heightIn(min = 48.dp),
        colors = ButtonDefaults.textButtonColors(contentColor = CoderTheme.colors.contentSecondary)) {
        icon(selected)
        Spacer(Modifier.width(8.dp))
        Text(selected.name, Modifier.weight(1f, fill = false).clearAndSetSemantics { contentDescription = label },
            style = CoderTheme.type.listSupporting, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.width(4.dp))
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp).disclosure(expanded = true))
    }
    if (open) {
        val title = stringResource(R.string.new_chat_org_search)
        val options = remember(organizations) { organizations.associateBy { it.id } }
        AgentSheet(onDismissRequest = { open = false }, modifier = Modifier.semantics { paneTitle = title }) {
            ChoiceList(options.values.map { it.id to it.name }, selected.id, R.string.new_chat_org_search,
                R.string.new_chat_org_empty, aliases = options.mapValues { it.value.slug },
                leading = { icon(options.getValue(it)) }) { id ->
                open = false
                if (id != selected.id) {
                    if (removesAttachments) pending = id else onSelect(id)
                }
            }
        }
    }
    pending?.let { id ->
        AlertDialog(onDismissRequest = { pending = null },
            title = { Text(stringResource(R.string.new_chat_org_change)) },
            text = { Text(stringResource(R.string.new_chat_org_attachments)) },
            confirmButton = { TextButton(onClick = { pending = null; onSelect(id) }) {
                Text(stringResource(R.string.new_chat_org_continue))
            } },
            dismissButton = { TextButton(onClick = { pending = null }) { Text(stringResource(android.R.string.cancel)) } })
    }
}
