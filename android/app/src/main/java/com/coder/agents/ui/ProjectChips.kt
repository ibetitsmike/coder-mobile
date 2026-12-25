package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ProjectActivityKind
import com.coder.agents.chats.ProjectScope
import com.coder.agents.chats.emojiFromIconPath
import com.coder.agents.ui.theme.CoderTheme

internal val LocalProjectIcons = staticCompositionLocalOf<DeploymentIcons?> { null }

@Composable
internal fun ProjectSheet(
    scope: ProjectScope,
    counts: Map<String?, Int>?,
    loadIcons: Boolean,
    onSelect: (String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val title = stringResource(R.string.projects_title)
    var search by rememberSaveable { mutableStateOf("") }
    val found = scope.menu(Int.MAX_VALUE).filter { it.name.contains(search.trim(), ignoreCase = true) }
    AgentSheet(onDismissRequest = onDismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        Text(
            title,
            style = CoderTheme.type.listTitle,
            color = CoderTheme.colors.contentPrimary,
            modifier = Modifier.padding(horizontal = 24.dp, vertical = 12.dp).semantics { heading() },
        )
        SearchField(search, { search = it }, stringResource(R.string.scope_search), Modifier.padding(start = 24.dp, end = 24.dp, bottom = 8.dp))
        LazyColumn(Modifier.fillMaxWidth().selectableGroup().padding(bottom = 8.dp)) {
            if (found.isEmpty()) item {
                Text(stringResource(R.string.new_chat_project_empty), Modifier.padding(horizontal = 24.dp, vertical = 12.dp),
                    style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
            }
            items(found, key = { it.id }) { project ->
                ProjectSheetRow(
                    project = project,
                    count = counts?.getOrDefault(project.id, 0),
                    selected = scope.id == project.id,
                    loadIcon = loadIcons,
                    mark = scope.mark(project),
                    onPick = {
                        onSelect(project.id)
                        onDismiss()
                    },
                )
            }
        }
    }
}

@Composable
internal fun UnreadDot(modifier: Modifier = Modifier) {
    Box(modifier.size(8.dp).background(CoderTheme.colors.contentLink, CircleShape))
}

@Composable
internal fun ProjectActivityKind.label(): String? = when (this) {
    ProjectActivityKind.NeedsAttention -> stringResource(R.string.projects_activity_needs_attention)
    ProjectActivityKind.Thinking -> stringResource(R.string.working)
    ProjectActivityKind.Unread -> stringResource(R.string.chat_row_unread)
    ProjectActivityKind.Read, ProjectActivityKind.NoChats -> null
}

/** A project's tile with its mark, which differ in shape too. */
@Composable
internal fun MarkedTile(project: ChatProject, mark: ProjectActivityKind?, loadIcon: Boolean = true) {
    Box {
        ProjectTile(project, loadIcon)
        val corner = Modifier.align(Alignment.TopEnd).offset(x = 5.dp, y = (-5).dp)
        when (mark) {
            ProjectActivityKind.NeedsAttention -> Icon(painterResource(R.drawable.ic_octagon_alert), null,
                corner.size(12.dp).background(CoderTheme.colors.surfacePrimary, CircleShape), tint = CoderTheme.colors.contentWarning)
            ProjectActivityKind.Thinking -> Box(corner.background(CoderTheme.colors.surfacePrimary, CircleShape)) { CoderSpinner(11.dp, label = null) }
            ProjectActivityKind.Unread -> UnreadDot(Modifier.align(Alignment.TopEnd).offset(x = 3.dp, y = (-3).dp))
            else -> Unit
        }
    }
}

@Composable
internal fun ProjectCount(count: Int) {
    val label = pluralStringResource(R.plurals.projects_count, count, count)
    Text(count.toString(), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary,
        modifier = Modifier.semantics { contentDescription = label })
}

@Composable
internal fun ProjectSheetRow(project: ChatProject, count: Int?, selected: Boolean,
    loadIcon: Boolean = true, mark: ProjectActivityKind? = null, onPick: () -> Unit) {
    val colors = CoderTheme.colors
    val state = mark?.label()
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onPick)
            .semantics { if (state != null) stateDescription = state }
            .padding(horizontal = 24.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        MarkedTile(project, mark, loadIcon)
        Text(
            project.name,
            style = CoderTheme.type.listTitle,
            color = colors.contentPrimary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (count != null) ProjectCount(count)
        if (selected) {
            Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), tint = colors.contentPrimary)
        }
    }
}

@Composable
internal fun ProjectTile(project: ChatProject, loadIcon: Boolean = true) {
    IconTile(project.name, project.icon, loadIcon)
}

@Composable
internal fun IconTile(name: String, source: String?, loadIcon: Boolean = true, size: Dp = 20.dp) {
    // A stored emoji path draws locally from its value (DECISIONS P27);
    // anything else loads through the deployment's icon store.
    val emoji = remember(source) { source?.let(::emojiFromIconPath) }
    val icon = if (emoji == null) LocalProjectIcons.current?.image(source, loadIcon) else null
    val colors = CoderTheme.colors
    Box(
        Modifier.clearAndSetSemantics {}.size(size).background(colors.surfaceSecondary, RoundedCornerShape(size / 5))
            .border(1.dp, colors.borderDefault, RoundedCornerShape(size / 5)),
        contentAlignment = Alignment.Center,
    ) {
        if (emoji != null) {
            EmojiIcon(emoji, size * 0.55f)
        } else if (icon != null) {
            Image(icon, null, Modifier.size(size * 0.8f))
        } else {
            Text(
                if (name.isEmpty()) "" else String(Character.toChars(name.codePointAt(0))).uppercase(),
                style = CoderTheme.type.label,
                fontSize = (size.value * 0.5f).sp,
                maxLines = 1,
                color = colors.contentSecondary,
            )
        }
    }
}
