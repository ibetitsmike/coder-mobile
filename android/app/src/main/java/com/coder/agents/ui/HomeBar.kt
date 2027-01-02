package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarDefaults
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

// Material's gap between two items, and the room that a label leaves in its item.
private val labelGap = 8.dp

internal enum class HomeTab(val label: Int, val icon: Int) {
    Chats(R.string.home_agents, R.drawable.ic_tab_agents),
    Projects(R.string.projects_title, R.drawable.ic_tab_projects),
    Automate(R.string.automations_title, R.drawable.ic_tab_automate),
    Workspaces(R.string.workspaces_title, R.drawable.ic_workspaces),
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

/** All labels get smaller together until the widest fits [width]. */
@Composable
internal fun tabLabelStyle(tabs: List<HomeTab>, width: Dp): TextStyle {
    val type = CoderTheme.type.label
    val scale = (width / widestLabel(tabs, type)).coerceAtMost(1f)
    // A little less, or rounding could still cut the widest label.
    return if (scale < 1f) type.scaled(scale * 0.99f, LocalDensity.current) else type
}

@Composable
private fun HomeTab.needsYouLabel(count: Int): String? =
    if (this == HomeTab.Chats && count > 0) pluralStringResource(R.plurals.home_needs_you, count, count) else null

@Composable
internal fun TabIcon(tab: HomeTab, needsYou: Int, modifier: Modifier = Modifier) {
    BadgedBox(badge = {
        // Beside the eyes of the figure. The label says the number.
        if (tab == HomeTab.Chats && needsYou > 0) Badge(Modifier.offset(x = 7.dp).clearAndSetSemantics {}) {
            // The badge does not grow with large text, so the number must not either.
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density)) { Text("$needsYou") }
        }
    }, modifier) { Icon(painterResource(tab.icon), null, Modifier.size(22.dp)) }
}

@Composable
internal fun TabLabel(tab: HomeTab, needsYou: Int, style: TextStyle) {
    val description = tab.needsYouLabel(needsYou)
    Text(stringResource(tab.label), if (description == null) Modifier else Modifier.semantics { contentDescription = description },
        style = style, maxLines = 1, softWrap = false, overflow = TextOverflow.Visible)
}

@Composable
internal fun HomeBar(tabs: List<HomeTab>, selected: HomeTab?, needsYou: Int, onSelect: (HomeTab) -> Unit) {
    BoxWithConstraints(Modifier.fillMaxWidth().background(NavigationBarDefaults.containerColor)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom))) {
        val style = tabLabelStyle(tabs, maxWidth / tabs.size - labelGap * 2)
        NavigationBar(windowInsets = WindowInsets(0)) {
            tabs.forEach { tab ->
                NavigationBarItem(
                    selected = tab == selected,
                    onClick = { onSelect(tab) },
                    icon = { TabIcon(tab, needsYou) },
                    label = { TabLabel(tab, needsYou, style) },
                    colors = NavigationBarItemDefaults.colors(selectedTextColor = CoderTheme.colors.contentPrimary),
                )
            }
        }
    }
}
