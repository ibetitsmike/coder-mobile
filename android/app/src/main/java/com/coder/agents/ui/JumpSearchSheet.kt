package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.JumpResult
import com.coder.agents.JumpSearch
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

/** The field keeps focus, so the arrow keys pick a result and Enter opens it while the user types. */
@Composable
internal fun JumpSearchSheet(search: JumpSearch, onOpen: (JumpResult) -> Unit, onDismiss: () -> Unit) {
    val title = stringResource(R.string.jump_title)
    val query = search.query
    LaunchedEffect(search, query) { search.load(query) }
    val results = search.results(stringResource(R.string.new_chat))
    var selection by remember(query) { mutableStateOf<String?>(null) }
    val index = results.indexOfFirst { it.key == selection }.coerceAtLeast(0)
    val selected = results.getOrNull(index)
    val list = rememberLazyListState()
    LaunchedEffect(selected?.key) {
        val shown = list.layoutInfo.visibleItemsInfo.any {
            it.key == selected?.key && it.offset >= 0 && it.offset + it.size <= list.layoutInfo.viewportEndOffset
        }
        if (!shown) list.scrollToItem(index)
    }
    val style = CoderTheme.type.bodySmall
    AgentSheet(onDismiss, Modifier.semantics { paneTitle = title }) {
        Column(Modifier.fillMaxWidth().fillMaxHeight()) {
            SearchField(search.text, { search.text = it }, title, Modifier.padding(horizontal = 16.dp).onPreviewKeyEvent { event ->
                val step = when (event.key) {
                    Key.DirectionDown -> 1
                    Key.DirectionUp -> -1
                    Key.Enter, Key.NumPadEnter, Key.Escape -> 0
                    else -> return@onPreviewKeyEvent false
                }
                if (event.type == KeyEventType.KeyDown) when {
                    event.key == Key.Escape -> onDismiss()
                    step == 0 -> selected?.let(onOpen)
                    results.isNotEmpty() -> selection = results[(index + step).mod(results.size)].key
                }
                true
            }, autofocus = true, onGo = { selected?.let(onOpen) }) {
                if (search.loading) CoderSpinner()
                if (search.text.isNotEmpty()) IconButton(onClick = { search.text = "" }) {
                    Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.personal_instructions_clear))
                }
            }
            if (search.chatsFailed) Text(stringResource(R.string.jump_chats_failed), Modifier.padding(20.dp, 8.dp), style = style)
            if (search.workspacesFailed) Text(stringResource(R.string.jump_workspaces_failed), Modifier.padding(20.dp, 8.dp), style = style)
            if (results.isEmpty() && !search.loading) {
                Text(stringResource(R.string.jump_none, query), Modifier.fillMaxWidth().padding(20.dp, 24.dp)
                    .semantics { liveRegion = LiveRegionMode.Polite }, style = CoderTheme.type.body, textAlign = TextAlign.Center)
            }
            LazyColumn(Modifier.fillMaxWidth().weight(1f), list, PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                items(results, key = { it.key }) { result -> JumpRow(result, result == selected) { onOpen(result) } }
            }
        }
    }
}

@Composable
private fun JumpRow(result: JumpResult, selected: Boolean, onOpen: () -> Unit) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(10.dp)
    val (icon, name, detail) = when (result) {
        JumpResult.NewChat -> Triple(R.drawable.ic_queue_edit, stringResource(R.string.new_chat), null)
        is JumpResult.Chat -> Triple(R.drawable.ic_agents_tab, result.row.title,
            result.row.summary?.ifBlank { null } ?: shownChatStatus(result.row.shownStatus) ?: result.row.shownStatus.wire)
        is JumpResult.Space -> with(result.row) {
            Triple(R.drawable.ic_workspaces, name, stringResource(R.string.jump_workspace, ownerName, template,
                build.status.label?.let { stringResource(it) } ?: build.status.wire))
        }
    }
    Row(Modifier.fillMaxWidth().clip(shape).background(if (selected) colors.surfaceTertiary else colors.surfaceRaised)
        .selectable(selected, onClick = onOpen).heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 12.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Icon(painterResource(icon), null, Modifier.size(24.dp), tint = colors.contentSecondary)
        Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
            Text(name, style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (detail != null) Text(detail, style = CoderTheme.type.bodySmall, color = colors.contentSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (selected) Icon(painterResource(R.drawable.ic_key_return), null, Modifier.size(20.dp), tint = colors.contentSecondary)
    }
}
