package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.emojiFromIconPath
import com.coder.agents.ui.theme.CoderTheme

internal val LocalProjectIcons = staticCompositionLocalOf<DeploymentIcons?> { null }

@Composable
internal fun ProjectSheet(
    projects: List<ChatProject>,
    counts: Map<String?, Int>?,
    selected: String?,
    loadIcons: Boolean,
    onSelect: (String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val title = stringResource(R.string.projects_title)
    AgentSheet(onDismissRequest = onDismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        Text(
            title,
            style = CoderTheme.type.listTitle,
            color = CoderTheme.colors.contentPrimary,
            modifier = Modifier.padding(horizontal = 24.dp, vertical = 12.dp).semantics { heading() },
        )
        LazyColumn(Modifier.fillMaxWidth().selectableGroup().padding(bottom = 8.dp)) {
            items(projects, key = { it.id }) { project ->
                val isSelected = selected == project.id
                ProjectSheetRow(
                    project = project,
                    count = counts?.getOrDefault(project.id, 0),
                    selected = isSelected,
                    loadIcon = loadIcons,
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
internal fun ProjectCount(count: Int) {
    val label = pluralStringResource(R.plurals.projects_count, count, count)
    Text(count.toString(), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary,
        modifier = Modifier.semantics { contentDescription = label })
}

@Composable
internal fun ProjectSheetRow(project: ChatProject, count: Int?, selected: Boolean,
    loadIcon: Boolean = true, onPick: () -> Unit) {
    val colors = CoderTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onPick)
            .padding(horizontal = 24.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        ProjectTile(project, loadIcon)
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
            Text(emoji, fontSize = (size.value * 0.55f).sp, maxLines = 1)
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
