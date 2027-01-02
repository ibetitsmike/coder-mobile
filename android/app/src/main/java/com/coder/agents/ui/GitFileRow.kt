package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.files.fileNameText
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale

@Composable
internal fun GitFileRow(
    path: String,
    status: String,
    additions: Int,
    deletions: Int,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val largeText = LocalDensity.current.fontScale > largeTextScale
    val shownPath = fileNameText(path)
    val directory = shownPath.substringBeforeLast('/', "").takeIf { it.isNotEmpty() }
    Row(
        modifier.fillMaxWidth().heightIn(min = 64.dp).clickable(role = Role.Button, onClick = onOpen)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(if (largeText) 8.dp else 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        StatusBadge(status)
        GitMetadataRow(Modifier.weight(1f)) {
            Column(Modifier.padding(end = 8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    shownPath.substringAfterLast('/'),
                    style = CoderTheme.type.code,
                    maxLines = if (largeText) 2 else 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (directory != null) {
                    Text(
                        "$directory/",
                        style = CoderTheme.type.mono,
                        color = CoderTheme.colors.contentSecondary,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (additions != 0 || deletions != 0) LineCounts(additions, deletions)
        }
        Icon(
            painterResource(R.drawable.ic_conversation_chevron),
            null,
            Modifier.size(16.dp),
            tint = CoderTheme.colors.contentSecondary,
        )
    }
}

internal fun fileStatusLabel(status: String): Int? = when (status) {
    "A" -> R.string.git_added
    "M" -> R.string.git_modified
    "D" -> R.string.git_deleted
    "R" -> R.string.git_renamed
    else -> null
}

@Composable
internal fun StatusBadge(status: String) {
    val label = fileStatusLabel(status)?.let { stringResource(it) } ?: status
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(6.dp)
    val (content, surface, border) = when (status) {
        "M" -> Triple(colors.badgeSkyContent, colors.badgeSkySurface, colors.badgeSkyBorder)
        "A" -> Triple(colors.badgeGreenContent, colors.badgeGreenSurface, colors.badgeGreenBorder)
        "D" -> Triple(colors.badgeRedContent, colors.badgeRedSurface, colors.badgeRedBorder)
        else -> Triple(colors.contentSecondary, colors.surfaceSecondary, colors.borderDefault)
    }
    // As wide as the widest letter, so that the names beside the badges line up.
    val width = 12.dp + with(LocalDensity.current) { 14.sp.toDp() }
    Text(
        status,
        style = CoderTheme.type.caption,
        color = content,
        textAlign = TextAlign.Center,
        modifier = Modifier
            .clearAndSetSemantics { contentDescription = label }
            .heightIn(min = 24.dp)
            .widthIn(min = width)
            .background(surface, shape)
            .border(1.dp, border, shape)
            .padding(horizontal = 6.dp, vertical = 4.dp),
    )
}
