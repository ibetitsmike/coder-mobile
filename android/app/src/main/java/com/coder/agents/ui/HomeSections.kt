package com.coder.agents.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

/** The room above a screen's header. Beside the rail the header needs none. */
private val headerRoom = 44.dp
private val noPageAccount: @Composable () -> Unit = {}

@Composable
internal fun Modifier.screenInsets() = windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = headerRoom)))

internal enum class HomeSection { Agents, Workspaces, Settings }

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun HomeSections(
    selection: ChatSelection,
    chats: LazyListState,
    workspaceList: LazyListState,
    settingsScroll: ScrollState,
    workspaces: (@Composable (LazyListState, Dp) -> Unit)?,
    settings: (@Composable (ScrollState, Dp) -> Unit)?,
    onCreate: () -> Unit,
    onSearch: (() -> Unit)?,
    onDetailBack: (() -> Unit)?,
    hidesTabs: Boolean,
    previewChats: @Composable (Dp) -> Unit,
    account: @Composable () -> Unit,
    offersAutomations: Boolean = false,
    onShow: (HomeTab) -> Unit = selection::show,
    needsYou: Int = 0,
    agents: @Composable (Dp) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val sections = listOfNotNull(HomeSection.Agents, HomeSection.Workspaces.takeIf { workspaces != null },
        HomeSection.Settings.takeIf { settings != null })
    val tabs = listOfNotNull(
        HomeTab.Chats,
        HomeTab.Projects,
        HomeTab.Automate.takeIf { offersAutomations },
        HomeTab.Workspaces.takeIf { workspaces != null },
    )
    val current = selection.section.takeIf { it in sections } ?: HomeSection.Agents
    fun select(tab: HomeTab) {
        val pageOpen = when (tab) {
            HomeTab.Automate -> selection.automation != null
            HomeTab.Projects -> selection.projectPage != null || selection.chatId != null || selection.creating
            else -> false
        }
        if (selection.tab == tab && !pageOpen) scope.launch {
            when (tab) {
                HomeTab.Chats -> chats.animateScrollToItem(0)
                HomeTab.Projects -> selection.projectsList.animateScrollToItem(0)
                HomeTab.Automate -> selection.automationsList.animateScrollToItem(0)
                HomeTab.Workspaces -> workspaceList.animateScrollToItem(0)
            }
        } else onShow(tab)
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val width = maxWidth
        val rail = if (width >= railThreshold) {
            railLayout(width, with(LocalDensity.current) { CoderTheme.type.label.fontSize.toDp() })
        } else null
        val detail = current == HomeSection.Agents &&
            (selection.creating || selection.chatId != null || selection.managingProjects || selection.projectPage != null)
        val projectsShown = current == HomeSection.Agents && selection.managingProjects &&
            selection.projectPage == null && selection.chatId == null && !selection.creating
        val homeBarVisible = rail == null && !WindowInsets.isImeVisible &&
            (!detail || projectsShown) && !(hidesTabs && current == HomeSection.Workspaces)
        val railRoom = WindowInsets(top = 28.dp, bottom = 16.dp)
        val insets = if (rail != null) WindowInsets.safeDrawing.union(railRoom)
            else WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)
        val bottomBar: @Composable (Boolean) -> Unit = { moves ->
            if (!WindowInsets.isImeVisible) {
                HomeBar(
                    tabs = tabs,
                    selected = selection.tab,
                    needsYou = needsYou,
                    moves = moves,
                    onSelect = ::select,
                )
            }
        }
        val back: (() -> Unit)? = when {
            current != HomeSection.Agents -> ({ selection.backFromSettings() })
            detail -> onDetailBack
            else -> null
        }
        val railStyle = rail?.let { railLabelStyle(tabs, it.width) }
        val figure = if (railStyle == null || WindowInsets.isImeVisible) null else with(LocalDensity.current) {
            // Without the keyboard, whose every step would compose all of this again.
            val edges = WindowInsets.systemBars.union(WindowInsets.displayCutout).union(railRoom)
            railFigure(maxHeight, edges.getTop(this).toDp(), edges.getBottom(this).toDp(),
                buttons = WindowInsets.tappableElement.getBottom(this).toDp(),
                content = railContent(tabs.size, railStyle.lineHeight.toDp(), onSearch != null), needsYou = needsYou > 0)
        }
        val motion = if (figure != null) rememberFigureMotion(needsYou > 0) else null
        Row(Modifier.fillMaxSize().windowInsetsPadding(insets)) {
            if (rail != null && railStyle != null) {
                HomeRail(tabs, selection.tab, needsYou, railStyle, motion, account, onCreate, onSearch, ::select, Modifier.width(rail.width))
            }
            Column(Modifier.weight(1f).padding(end = rail?.endInset ?: 0.dp)) {
                val body = if (rail != null) Modifier.consumeWindowInsets(WindowInsets(top = headerRoom)) else Modifier
                // One place for both layouts, or a resize across the breakpoint loses the state of the page.
                CompositionLocalProvider(LocalPageAccount provides if (rail == null) account else noPageAccount) {
                    BackReveal(listOf(selection.section, selection.chatId, selection.creating,
                        selection.managingProjects, selection.projectPage), back,
                        animate = selection.backToChats && (rail == null || !detail),
                        modifier = Modifier.weight(1f).then(body).clipToBounds(), destination = {
                            Column(Modifier.fillMaxSize()) {
                                Box(Modifier.weight(1f)) { previewChats(width) }
                                if (rail == null && detail && !projectsShown) bottomBar(false)
                            }
                        }) { foreground ->
                        Box(foreground) {
                            when (current) {
                                HomeSection.Workspaces -> workspaces?.invoke(workspaceList, width)
                                HomeSection.Settings -> settings?.invoke(settingsScroll, width)
                                HomeSection.Agents -> agents(width)
                            }
                            if (homeBarVisible) {
                                Box(
                                    Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(12.dp)
                                        .background(Brush.verticalGradient(
                                            listOf(Color.Transparent, CoderTheme.colors.surfacePrimary),
                                        )),
                                )
                            }
                        }
                    }
                }
                if (homeBarVisible) bottomBar(true)
            }
        }
        if (figure != null && motion != null) RailFigure(figure, motion)
    }
}
