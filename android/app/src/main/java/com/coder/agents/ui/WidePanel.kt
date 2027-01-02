package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Badge
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.OverviewSection
import com.coder.agents.conversation.PanelTab
import com.coder.agents.git.GitPanel
import com.coder.agents.ui.theme.CoderTheme

/** What a wide window's panel shows beyond its tab, for one visit. */
internal class PanelPlace {
    /** The page of the overview. */
    var page by mutableStateOf<OverviewSection?>(null)
    /** Whether the panel takes the room of the list and the chat. */
    var full by mutableStateOf(false)
    /** The unread chats of the list, which full size covers. */
    var unread by mutableIntStateOf(0)

    fun select(tab: PanelTab) {
        page = null
        // A preview at full size has no chips to leave it, so it always starts beside the chat.
        if (!tab.hasFullSize || tab == PanelTab.Preview) full = false
    }

    /** The tab can go away under full size, for example with its workspace. The next one starts beside the chat. */
    fun shows(tab: PanelTab?) {
        if (tab?.hasFullSize != true) full = false
    }

    /** One step back. False where the panel itself has to close. */
    fun back(panel: GitPanel, navigate: (GitPanel?) -> Unit): Boolean {
        val deeper = panel.back().takeIf { panel.tab == PanelTab.Git }
        when {
            deeper != null -> navigate(deeper)
            panel.tab == PanelTab.Summary && page != null -> page = null
            full -> full = false
            else -> return false
        }
        return true
    }

    /** Brings the message field into reach. A phone's sheet has to close for that. */
    fun showField(pane: Boolean, close: () -> Unit) {
        if (pane) full = false else close()
    }

    fun reset() {
        page = null
        full = false
    }

    companion object {
        val saver = listSaver<PanelPlace, String>(
            save = { listOf(it.page?.name.orEmpty(), it.full.toString()) },
            restore = { saved -> PanelPlace().apply {
                page = OverviewSection.entries.firstOrNull { it.name == saved[0] }
                full = saved[1].toBoolean()
            } },
        )
    }
}

internal val PanelTab.hasFullSize get() = this != PanelTab.Summary

@Composable
internal fun PanelChip(label: String, selected: Boolean, onSelect: () -> Unit) {
    val colors = CoderTheme.colors
    val position = remember { BringIntoViewRequester() }
    if (selected) LaunchedEffect(Unit) { position.bringIntoView() }
    Box(Modifier.bringIntoViewRequester(position).heightIn(min = 48.dp).selectable(selected, role = Role.Tab, onClick = onSelect),
        contentAlignment = Alignment.Center) {
        Row(Modifier.heightIn(min = 34.dp).clip(CircleShape)
            .then(if (selected) Modifier.background(colors.surfaceTertiary) else Modifier.border(1.dp, colors.borderDefault, CircleShape))
            .padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(16.dp), tint = colors.contentPrimary)
            Text(label, style = CoderTheme.type.label, maxLines = 1, softWrap = false,
                color = if (selected) colors.contentPrimary else colors.contentSecondary)
        }
    }
}

@Composable
internal fun PanelChips(modifier: Modifier, content: @Composable RowScope.() -> Unit) {
    Row(modifier.horizontalScroll(rememberScrollState()).selectableGroup(), horizontalArrangement = Arrangement.spacedBy(6.dp), content = content)
}

/** The line under the chips: what shows, and its buttons. [actions] are behind a tap or a hold on the name. */
@Composable
internal fun PanelHead(title: String, icon: Int? = null, onBack: (() -> Unit)? = null, actions: List<RowAction> = emptyList(),
    buttons: @Composable RowScope.() -> Unit = {}) {
    val menu = remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(start = if (onBack == null) 16.dp else 8.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) BackButton(onBack)
        Box(Modifier.weight(1f)) {
            Row(Modifier.heightIn(min = 48.dp).then(if (actions.isEmpty()) Modifier else Modifier.holdFor(actions, menu)),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (icon != null) Icon(painterResource(icon), null, Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
                Text(title, Modifier.semantics { heading() }, style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            RowActionMenu(actions, menu)
        }
        buttons()
    }
}

@Composable
internal fun FullSizeButton(place: PanelPlace) {
    val focus = LocalFocusManager.current
    PanelButton(if (place.full) R.drawable.ic_smaller else R.drawable.ic_full_size,
        stringResource(if (place.full) R.string.panel_smaller else R.string.panel_full_size), unread = if (place.full) place.unread else 0) {
        // The message field it belongs to goes out of reach.
        if (!place.full) focus.clearFocus()
        place.full = !place.full
    }
}

@Composable
internal fun PanelButton(icon: Int, label: String, unread: Int = 0, onClick: () -> Unit) = Box(Modifier.size(48.dp)) {
    IconButton(onClick = onClick, modifier = Modifier.fillMaxSize()) {
        Icon(painterResource(icon), label, Modifier.size(20.dp), tint = CoderTheme.colors.contentPrimary)
    }
    // At the corner of the button, or it would cover the small icon.
    Box(Modifier.align(Alignment.TopEnd).padding(3.dp)) { UnreadBadge(unread) }
}

/** Stands on the button that brings the hidden list back. */
@Composable
internal fun UnreadBadge(unread: Int) {
    if (unread == 0) return
    val label = pluralStringResource(R.plurals.chat_unread_count, unread, unread)
    Badge(Modifier.clearAndSetSemantics { contentDescription = label },
        containerColor = CoderTheme.colors.surfaceInvert, contentColor = CoderTheme.colors.contentInvert) {
        Text(unread.toString())
    }
}

internal val LocalPanelPlace = compositionLocalOf<PanelPlace?> { null }

@Composable
internal fun PanelCard(content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(14.dp)
    Column(Modifier.fillMaxWidth().clip(shape).border(1.dp, CoderTheme.colors.borderDefault, shape), content = content)
}
