package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

/** What the button that creates shows and says in a place. */
internal fun HomeTab.createButton(): Pair<Int, Int> = when (this) {
    HomeTab.Chats -> R.drawable.ic_chat_new to R.string.new_chat
    HomeTab.Projects -> R.drawable.ic_project_new to R.string.projects_new
    HomeTab.Automate -> R.drawable.ic_automation_new to R.string.automations_new
    HomeTab.Workspaces -> R.drawable.ic_workspace_new to R.string.create_title
}

/** The end of a wide window: the picture, what the open chat has, and the button that creates what the place lists. */
@Composable
internal fun SideColumn(
    place: HomeTab?,
    account: @Composable () -> Unit,
    /** Opens the closed rail where no list has the button for it. */
    onRail: (() -> Unit)?,
    running: Boolean,
    onWorkspace: (() -> Unit)?,
    /** Takes the place of [onWorkspace] while the workspace lies over its chat. */
    onBackToChat: (() -> Unit)?,
    onShare: (() -> Unit)?,
    onCreate: (() -> Unit)?,
    /** Takes the place of everything else. */
    preview: FullPreview? = null,
) {
    val colors = CoderTheme.colors
    if (preview != null) return Box(Modifier.width(sideColumnWidth).fillMaxHeight().padding(top = 4.dp),
        contentAlignment = Alignment.TopCenter) {
        Column(Modifier.border(1.dp, colors.borderDefault, CircleShape)) {
            FullSizeButton(preview.place)
            val reload = preview.reload
            if (reload != null) Box {
                val refresh = preview.refresh
                val state = refresh.help?.takeIf { refresh.offered }?.let { stringResource(it) }
                IconButton(onClick = reload, modifier = Modifier.size(48.dp)) {
                    Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.preview_reload),
                        Modifier.size(20.dp).semantics { if (state != null) stateDescription = state }, tint = colors.contentPrimary)
                }
                if (state != null) Box(Modifier.align(Alignment.TopEnd).padding(10.dp).size(8.dp)
                    .background(colors.contentWarning, CircleShape))
            }
        }
    }
    Column(Modifier.width(sideColumnWidth).fillMaxHeight().padding(top = 4.dp, bottom = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            account()
            if (onRail != null) RoundButton(R.drawable.ic_menu, stringResource(R.string.rail_open), onClick = onRail)
            if (onBackToChat != null) RoundButton(R.drawable.ic_back, stringResource(R.string.column_back_to_chat), onClick = onBackToChat)
            else if (onWorkspace != null || onShare != null) Column(Modifier.border(1.dp, colors.borderDefault, CircleShape)) {
                if (onWorkspace != null) {
                    val state = stringResource(R.string.column_workspace_running)
                    IconButton(onClick = onWorkspace, modifier = Modifier.size(48.dp)) {
                        Icon(painterResource(R.drawable.ic_workspaces), stringResource(R.string.column_workspace),
                            Modifier.size(20.dp).semantics { if (running) stateDescription = state },
                            tint = if (running) colors.contentSuccess else colors.contentSecondary)
                    }
                }
                if (onShare != null) IconButton(onClick = onShare, modifier = Modifier.size(48.dp)) {
                    Icon(painterResource(R.drawable.ic_share_nodes), stringResource(R.string.action_share),
                        Modifier.size(20.dp), tint = colors.contentSecondary)
                }
            }
        }
        if (place != null && onCreate != null) {
            val (icon, label) = place.createButton()
            RoundButton(icon, stringResource(label), filled = true, onClick = onCreate)
        }
    }
}
