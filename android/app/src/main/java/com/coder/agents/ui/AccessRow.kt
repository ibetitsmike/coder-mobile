package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

// A user or group in an access list, with its role at the end.
@Composable
internal fun AccessRow(title: String, subtitle: String?, group: Boolean, saving: Boolean, role: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(if (group) R.drawable.ic_shared else R.drawable.ic_person), null,
            Modifier.size(20.dp), tint = colors.contentSecondary)
        Column(Modifier.weight(1f)) {
            Text(title, style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!subtitle.isNullOrEmpty()) Text(subtitle, style = type.bodySmall, color = colors.contentSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (saving) CoderSpinner(size = 16.dp)
        role()
    }
}

// The role and its menu, which also removes the user or group.
@Composable
internal fun RoleMenu(
    role: String,
    roles: List<String>,
    label: @Composable (String) -> String,
    menuLabel: String,
    enabled: Boolean,
    onRole: (String) -> Unit,
    onRemove: () -> Unit,
    description: @Composable (String) -> String? = { null },
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Box {
        var menu by remember { mutableStateOf(false) }
        TextButton(onClick = { menu = true }, Modifier.semantics { contentDescription = menuLabel }, enabled = enabled) {
            Text(label(role), style = type.bodySmall)
            Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                Modifier.padding(start = 4.dp).size(16.dp).disclosure(expanded = true))
        }
        AgentMenu(menu, { menu = false }) {
            roles.forEach { option ->
                val detail = description(option)
                DropdownMenuItem(text = {
                    Column(if (detail == null) Modifier else Modifier.padding(vertical = 8.dp)) {
                        Text(label(option))
                        if (detail != null) Text(detail, style = type.caption, color = colors.contentSecondary)
                    }
                }, modifier = Modifier.semantics { selected = option == role },
                    trailingIcon = { if (option == role) Icon(painterResource(R.drawable.ic_check), null) },
                    onClick = {
                        menu = false
                        onRole(option)
                    })
            }
            HorizontalDivider(color = colors.borderDefault)
            DropdownMenuItem(text = { Text(stringResource(R.string.share_remove), color = colors.contentDestructive) },
                onClick = {
                    menu = false
                    onRemove()
                })
        }
    }
}

@Composable
internal fun AccessBadge(text: String) {
    val colors = CoderTheme.colors
    Text(text, Modifier.background(colors.surfaceTertiary, RoundedCornerShape(50)).padding(horizontal = 8.dp, vertical = 2.dp),
        style = CoderTheme.type.caption, color = colors.contentSecondary)
}
