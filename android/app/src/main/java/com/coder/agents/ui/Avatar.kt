package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.chats.emojiFromIconPath
import com.coder.agents.ui.theme.CoderTheme

/** A user's or group's picture, or the start of the name (Avatar.tsx). A group without a picture shows the group icon. */
@Composable
internal fun Avatar(name: String, url: String?, size: Dp, group: Boolean = false, initials: String = initials(name),
    radius: Dp = if (size < 40.dp) 4.dp else 6.dp) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(radius)
    Box(
        Modifier.clearAndSetSemantics {}.size(size).clip(shape).background(colors.surfaceSecondary)
            .border(1.dp, colors.borderDefault, shape),
        contentAlignment = Alignment.Center,
    ) {
        SuppliedIcon(url, size, emojiShare = 0.6f) {
            if (group) Icon(painterResource(R.drawable.ic_shared), null, Modifier.size(size * 0.6f), tint = colors.contentSecondary)
            else Text(initials, style = CoderTheme.type.label, fontSize = size.text(0.35f), maxLines = 1, color = colors.contentSecondary)
        }
    }
}

private val wordBreaks = charArrayOf(' ', '-', '_', '.')

internal fun initials(name: String): String = name.split(*wordBreaks).filter { it.isNotEmpty() }.take(2)
    .joinToString("") { String(Character.toChars(it.codePointAt(0))) }.uppercase()

/** An MCP server's icon, or the server symbol (MCPServerIcon.tsx). */
@Composable
internal fun McpIcon(url: String?, size: Dp) {
    Box(Modifier.clearAndSetSemantics {}.size(size).clip(RoundedCornerShape(3.dp)), contentAlignment = Alignment.Center) {
        SuppliedIcon(url, size, emojiShare = 0.8f) {
            Icon(painterResource(R.drawable.ic_tool_server), null, Modifier.fillMaxSize(), tint = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
internal fun McpTile(url: String?) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(6.dp)
    Box(Modifier.size(36.dp).background(colors.surfaceSecondary, shape).border(1.dp, colors.borderDefault, shape),
        contentAlignment = Alignment.Center) { McpIcon(url, 22.dp) }
}

/** The logos of the servers that are on, side by side. */
@Composable
internal fun McpIcons(servers: List<McpRow>, max: Int = 3) {
    Row(Modifier.clearAndSetSemantics {}, Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        for (server in servers.take(max)) McpIcon(server.iconUrl, 16.dp)
        val more = servers.size - max
        if (more > 0) Text("+$more", style = CoderTheme.type.label, maxLines = 1, color = CoderTheme.colors.contentSecondary)
    }
}

/** The image or emoji a deployment's icon field names. */
@Composable
internal fun SuppliedIcon(url: String?, size: Dp, emojiShare: Float, fallback: @Composable () -> Unit) {
    val emoji = remember(url) { url?.let(::emojiFromIconPath) }
    val image = if (emoji == null) LocalProjectIcons.current?.image(url) else null
    when {
        emoji != null -> EmojiIcon(emoji, size * emojiShare)
        image != null -> Image(image, null, Modifier.fillMaxSize())
        else -> fallback()
    }
}

/** An emoji as an icon. A line taller than the box around it would push the emoji down. */
@Composable
internal fun EmojiIcon(emoji: String, size: Dp) {
    val font = size.text(1f)
    Text(emoji, fontSize = font, maxLines = 1, softWrap = false, style = TextStyle(lineHeight = font,
        platformStyle = PlatformTextStyle(includeFontPadding = false),
        lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None)))
}

// The box keeps its size at larger font scales, so its text does too.
@Composable
private fun Dp.text(share: Float): TextUnit = (value * share / LocalDensity.current.fontScale).sp
