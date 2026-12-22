package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

internal data class PanelCapsule(val id: String, val label: String)

// The tabs under the panel's Terminal and Preview segments. Hold one to close it.
@Composable
internal fun PanelCapsules(group: String, items: List<PanelCapsule>, active: String?, onSelect: (String) -> Unit,
    onClose: (String) -> Unit, trailing: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 4.dp)
        .semantics { contentDescription = group; collectionInfo = CollectionInfo(1, items.size) },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (item in items) key(item.id) {
            Capsule(item.label, item.id == active, { onSelect(item.id) }, { onClose(item.id) })
        }
        trailing()
    }
}

@Composable
private fun Capsule(label: String, active: Boolean, onSelect: () -> Unit, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    val close = stringResource(R.string.panel_close_tab, label)
    var menu by remember { mutableStateOf(false) }
    val position = remember { BringIntoViewRequester() }
    if (active) LaunchedEffect(Unit) { position.bringIntoView() }
    Box(Modifier.bringIntoViewRequester(position)) {
        Surface(shape = CircleShape, color = if (active) colors.surfaceInvert else colors.surfaceSecondary,
            contentColor = if (active) colors.contentInvert else colors.contentSecondary,
            border = if (active) null else BorderStroke(1.dp, colors.borderSecondary),
            modifier = Modifier.minimumInteractiveComponentSize()) {
            Box(Modifier.combinedClickable(role = Role.Tab, onLongClick = { menu = true }, onClick = onSelect)
                .semantics { selected = active; customActions = listOf(CustomAccessibilityAction(close) { onClose(); true }) }
                .heightIn(min = 36.dp).widthIn(max = 220.dp).padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
                Text(label, style = CoderTheme.type.code, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = colors.surfaceRaised) {
            DropdownMenuItem(text = { Text(close, style = CoderTheme.type.bodySmall, color = colors.contentDestructive) },
                leadingIcon = { Icon(painterResource(R.drawable.ic_queue_remove), null, Modifier.size(20.dp), tint = colors.contentDestructive) },
                onClick = {
                    menu = false
                    onClose()
                })
        }
    }
}
