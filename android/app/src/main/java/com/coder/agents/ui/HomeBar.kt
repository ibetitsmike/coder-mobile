package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme

private val barEnd = 8.dp
private val labelGap = 4.dp

internal enum class HomeTab(val label: Int, val icon: Int) {
    Chats(R.string.home_agents, R.drawable.ic_tab_chats),
    Projects(R.string.projects_title, R.drawable.ic_tab_projects),
    Automate(R.string.automations_title, R.drawable.ic_tab_automate),
    Workspaces(R.string.workspaces_title, R.drawable.ic_workspaces),
}

/** Where the tabs start, how wide each one is, and how much smaller all labels are than their full size. */
internal data class HomeBarLayout(val start: Dp, val tab: Dp, val scale: Float)

/** [label] is the widest label at its full size. The room before the tabs gives way first, then all labels get smaller together. */
internal fun homeBarLayout(width: Dp, tabs: Int, label: Dp, start: Dp, leastStart: Dp): HomeBarLayout {
    val need = label + labelGap
    val from = (width - barEnd - need * tabs).coerceIn(leastStart, start)
    val tab = (width - barEnd - from) / tabs
    return HomeBarLayout(from, tab, ((tab - labelGap) / label).coerceAtMost(1f))
}

@Composable
internal fun widestLabel(tabs: List<HomeTab>, style: TextStyle): Dp {
    val labels = tabs.map { stringResource(it.label) }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    return remember(labels, style, density) {
        with(density) {
            labels.maxOf {
                measurer.measure(it, style, softWrap = false, maxLines = 1).size.width.toDp()
            }
        }
    }
}

@Composable
internal fun HomeTab.needsYouLabel(count: Int): String? =
    if (this == HomeTab.Chats && count > 0) pluralStringResource(R.plurals.home_needs_you, count, count) else null

@Composable
internal fun HomeBar(
    tabs: List<HomeTab>,
    selected: HomeTab?,
    onSelect: (HomeTab) -> Unit,
    modifier: Modifier = Modifier,
    needsYou: Int = 0,
    moves: Boolean = true,
) {
    val colors = CoderTheme.colors
    val motion = rememberFigureMotion(needsYou > 0, moves)
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .heightIn(min = 72.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.surfaceSecondary,
        contentColor = colors.contentPrimary,
        border = if (colors == CoderDarkPalette) null else BorderStroke(1.dp, colors.borderDefault),
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
    ) {
        BoxWithConstraints(Modifier.fillMaxWidth().heightIn(min = 72.dp).clip(RoundedCornerShape(16.dp))) {
            val style = CoderTheme.type.label.copy(
                fontSize = 11.sp,
                lineHeight = 13.sp,
                fontWeight = FontWeight.SemiBold,
            )
            val layout = homeBarLayout(maxWidth, tabs.size, widestLabel(tabs, style), 96.dp, 76.dp)
            Box(Modifier.align(Alignment.BottomStart).width(96.dp).height(72.dp)) {
                CoderFigure(motion = motion, modifier = Modifier.fillMaxSize())
            }
            Row(
                modifier = Modifier.fillMaxWidth().heightIn(min = 72.dp)
                    .padding(start = layout.start, end = barEnd).selectableGroup(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                tabs.forEachIndexed { index, tab ->
                    HomeBarItem(
                        tab = tab,
                        selected = selected == tab,
                        modifier = Modifier.width(layout.tab),
                        style = style,
                        scale = layout.scale,
                        onSelect = {
                            motion.taps.trySend(FigureTap.Tab(lookAt(index, tabs.size)))
                            onSelect(tab)
                        },
                        description = tab.needsYouLabel(needsYou),
                    )
                }
            }
        }
    }
}

@Composable
private fun HomeBarItem(
    tab: HomeTab,
    selected: Boolean,
    modifier: Modifier,
    style: TextStyle,
    scale: Float,
    onSelect: () -> Unit,
    description: String? = null,
) {
    val colors = CoderTheme.colors
    val color = selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
    val textScale = if (scale < 1f) scale * 0.99f else scale
    Column(
        modifier = modifier.heightIn(min = 72.dp).selectable(
            selected = selected,
            role = Role.Tab,
            interactionSource = null,
            indication = null,
            onClick = onSelect,
        ),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
    ) {
        Icon(
            painterResource(tab.icon),
            contentDescription = null,
            modifier = Modifier.size(22.dp),
            tint = color,
        )
        Text(
            stringResource(tab.label),
            modifier = Modifier.fillMaxWidth().then(
                if (description != null) Modifier.semantics { contentDescription = description } else Modifier,
            ),
            color = color,
            style = style.copy(
                fontSize = 11.sp * textScale,
                lineHeight = 13.sp * textScale,
            ),
            textAlign = TextAlign.Center,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Visible,
        )
    }
}
