package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

private val badgeStart = 8.dp
private val badgeEnd = 6.dp
private val badgeGap = 4.dp
private val badgeIcon = 14.dp
private val titleGap = 8.dp
private const val leastTitleScale = 0.7f
// Only large text comes here, and half of 200 % is still the normal size.
private const val leastScaleBelow = 0.5f

/** Leaves the demo at once. Null outside the demo. */
internal val LocalExitDemo = staticCompositionLocalOf<(() -> Unit)?> { null }

internal data class DemoTitleLayout(val beside: Boolean, val scale: Float)

/** The title gets a little smaller to stay beside the badge. Where that is not enough it goes below the badge. */
internal fun demoTitleLayout(room: Dp, badge: Dp, title: Dp): DemoTitleLayout {
    val beside = (room - badge - titleGap) / title
    return if (beside >= leastTitleScale) DemoTitleLayout(true, beside.coerceAtMost(1f))
    else DemoTitleLayout(false, (room / title).coerceIn(leastScaleBelow, 1f))
}

/** The style at [scale] of its size on the screen. Android enlarges small text more, so a part of the sp would be too wide. */
internal fun TextStyle.scaled(scale: Float, density: Density): TextStyle = if (scale >= 1f) this else with(density) {
    copy(fontSize = (fontSize.toPx() * scale).toSp(), lineHeight = (lineHeight.toPx() * scale).toSp())
}

@Composable
internal fun DemoTitle(title: String, style: TextStyle, onExit: () -> Unit, modifier: Modifier = Modifier) {
    val label = stringResource(R.string.demo_label)
    val badgeStyle = CoderTheme.type.caption
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(modifier) {
        val layout = with(LocalDensity.current) {
            fun width(text: String, style: TextStyle) = measurer.measure(text, style, softWrap = false, maxLines = 1).size.width.toDp()
            demoTitleLayout(maxWidth, width(label, badgeStyle) + badgeStart + badgeGap + badgeIcon + badgeEnd, width(title, style))
        }
        // A little less, or rounding could still cut the title.
        val scale = if (layout.scale < 1f) layout.scale * 0.99f else 1f
        val content: @Composable () -> Unit = {
            DemoBadge(label, badgeStyle, onExit)
            Text(title, Modifier.semantics { heading() }, maxLines = 1, overflow = TextOverflow.Ellipsis,
                style = style.scaled(scale, LocalDensity.current))
        }
        if (layout.beside) Row(horizontalArrangement = Arrangement.spacedBy(titleGap), verticalAlignment = Alignment.CenterVertically) { content() }
        else Column { content() }
    }
}

// A clickable Surface takes at least 48 dp of room.
@Composable
private fun DemoBadge(label: String, style: TextStyle, onExit: () -> Unit) {
    val colors = CoderTheme.colors
    val exit = stringResource(R.string.demo_exit)
    Surface(onExit, Modifier.semantics {
        role = Role.Button
        contentDescription = exit
    }, shape = RoundedCornerShape(5.dp), color = colors.surfaceSecondary, contentColor = colors.contentSecondary) {
        Row(Modifier.padding(start = badgeStart, end = badgeEnd, top = 3.dp, bottom = 3.dp),
            horizontalArrangement = Arrangement.spacedBy(badgeGap), verticalAlignment = Alignment.CenterVertically) {
            Text(label, style = style, maxLines = 1, softWrap = false)
            Icon(painterResource(R.drawable.ic_exit), null, Modifier.size(badgeIcon))
        }
    }
}

@Composable
internal fun DemoPicture(size: Dp, modifier: Modifier = Modifier, radius: Dp = 6.dp) {
    Image(painterResource(R.drawable.demo_user), null, modifier.size(size).clip(RoundedCornerShape(radius)))
}
