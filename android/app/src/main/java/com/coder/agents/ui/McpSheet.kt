package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

internal data class McpRow(
    val id: String,
    val name: String,
    val forced: Boolean,
    val selected: Boolean,
    val disconnected: Boolean,
    val iconUrl: String? = null,
)

@Composable
internal fun McpSheet(
    rows: List<McpRow>,
    disconnectedCount: Int,
    onToggle: ((String) -> Unit)?,
    onManage: () -> Unit,
    onConnect: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val title = stringResource(R.string.pinned_mcp)
    AgentSheet(onDismissRequest = onDismiss, modifier = Modifier.semantics { paneTitle = title }) {
        McpSheetContent(title, rows, disconnectedCount, onToggle, onManage, onConnect)
    }
}

@Composable
private fun McpSheetContent(
    title: String,
    rows: List<McpRow>,
    disconnectedCount: Int,
    onToggle: ((String) -> Unit)?,
    onManage: () -> Unit,
    onConnect: (String) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 16.dp)) {
        Text(title, style = type.listTitle, modifier = Modifier.padding(horizontal = 24.dp, vertical = 12.dp))
        HorizontalDivider(color = colors.borderDefault)
        if (rows.isEmpty()) {
            Text(stringResource(R.string.mcp_empty), style = type.caption, color = colors.contentSecondary,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 12.dp))
        }
        rows.forEach { row -> McpRowItem(row, onToggle) { onConnect(row.id) } }
        HorizontalDivider(Modifier.padding(top = 8.dp), color = colors.borderDefault)
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (rows.isEmpty()) Spacer(Modifier.weight(1f))
            else Text(
                if (disconnectedCount == 0) stringResource(R.string.mcp_all_connected)
                else pluralStringResource(R.plurals.mcp_disconnected, disconnectedCount, disconnectedCount),
                style = type.caption,
                color = colors.contentSecondary,
                modifier = Modifier.weight(1f).padding(end = 8.dp),
            )
            val manage = stringResource(R.string.mcp_manage_label)
            OutlinedButton(
                onClick = onManage,
                modifier = Modifier.heightIn(min = 48.dp).semantics(mergeDescendants = true) {
                    contentDescription = manage
                },
                contentPadding = PaddingValues(horizontal = 12.dp),
                shape = RoundedCornerShape(8.dp),
            ) {
                Text(stringResource(R.string.mcp_manage), style = type.bodySmall, fontWeight = FontWeight.Medium)
            }
        }
    }
}

@Composable
private fun McpRowItem(row: McpRow, onToggle: ((String) -> Unit)?, onConnect: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val label = when {
        row.forced -> stringResource(R.string.mcp_always_on, row.name)
        row.selected -> stringResource(R.string.mcp_disable, row.name)
        else -> stringResource(R.string.mcp_enable, row.name)
    }
    val canToggle = !row.forced && onToggle != null
    val rowModifier = when {
        row.disconnected -> Modifier.clickable(role = Role.Button, onClickLabel = stringResource(R.string.mcp_connect), onClick = onConnect)
        else -> Modifier.toggleable(value = row.selected, enabled = canToggle, role = Role.Switch, onValueChange = { onToggle?.invoke(row.id) })
            .semantics { contentDescription = label }
    }
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).then(rowModifier)
            .padding(horizontal = 24.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        McpIcon(row.iconUrl, 20.dp)
        Spacer(Modifier.width(12.dp))
        Text(
            row.name,
            style = type.listTitle,
            color = colors.contentPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (row.forced) {
            Icon(painterResource(R.drawable.ic_lock), null, Modifier.size(16.dp), tint = colors.contentSecondary)
        }
        if (row.disconnected) {
            val warning = stringResource(R.string.mcp_not_connected)
            Box(Modifier.padding(4.dp).size(8.dp).background(colors.contentWarning, CircleShape)
                .semantics { contentDescription = warning })
        } else {
            Switch(
                checked = row.selected,
                onCheckedChange = null,
                enabled = canToggle,
                colors = SwitchDefaults.colors(
                    checkedTrackColor = colors.surfaceInvert,
                    checkedThumbColor = colors.surfacePrimary,
                    disabledCheckedTrackColor = colors.contentSecondary,
                    disabledCheckedThumbColor = colors.surfacePrimary,
                    uncheckedTrackColor = Color.Transparent,
                    uncheckedBorderColor = colors.borderControl,
                    uncheckedThumbColor = colors.borderControl,
                ),
            )
        }
    }
}
