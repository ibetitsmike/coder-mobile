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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ProjectActivityKind
import com.coder.agents.chats.emojiFromIconPath
import com.coder.agents.ui.theme.CoderTheme

internal val LocalProjectIcons = staticCompositionLocalOf<DeploymentIcons?> { null }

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

@Composable
internal fun ProjectSheetRow(project: ChatProject, selected: Boolean, onPick: () -> Unit) {
    val colors = CoderTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onPick)
            .padding(horizontal = 24.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        ProjectTile(project)
        Text(
            project.name,
            style = CoderTheme.type.listTitle,
            color = colors.contentPrimary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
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
