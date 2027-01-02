package com.coder.agents.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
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
    onSearch: ((String) -> Unit)?,
    onDetailBack: (() -> Unit)?,
    hidesTabs: Boolean,
    previewChats: @Composable (Dp) -> Unit,
    account: @Composable () -> Unit,
    offersAutomations: Boolean = false,
    onShow: (HomeTab) -> Unit = selection::show,
    needsYou: Int = 0,
    // The list of Agents or Projects beside a page of another section.
    agentsList: @Composable (HomeTab) -> Unit = {},
    column: @Composable () -> Unit = {},
    // The panel of the chat is open.
    panelOpen: Boolean = false,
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
        val wide = selection.wide
        if (if (wide) selection.place == tab else selection.tab == tab && !pageOpen) scope.launch {
            when (tab) {
                HomeTab.Chats -> chats.animateScrollToItem(0)
                HomeTab.Projects -> selection.projectsList.animateScrollToItem(0)
                HomeTab.Automate -> selection.automationsList.animateScrollToItem(0)
                HomeTab.Workspaces -> workspaceList.animateScrollToItem(0)
            }
        }
        // In a wide window the shown place also brings back its hidden list.
        if (wide || selection.tab != tab || pageOpen) onShow(tab)
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val width = maxWidth
        val wide = width >= railThreshold
        val widths = LocalPaneWidths.current
        val openRail = if (wide && widths.railOpen) {
            railWidth(width, with(LocalDensity.current) { CoderTheme.type.label.fontSize.toDp() })
        } else null
        val fold = if (wide) separatingFold() else null
        val sides = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues()
        val body = width - sides.calculateLeftPadding(LayoutDirection.Ltr) - sides.calculateRightPadding(LayoutDirection.Ltr) -
            (openRail ?: 0.dp) - sideColumnWidth
        val fitsTrio = wide && fold == null && fitsThreePanes(body)
        val keepsList = fitsTrio && !widths.listHidden && !(panelOpen && widths.panelFull)
        SideEffect { widths.keepsList = keepsList }
        // In a smaller window, and at full size, the panel takes the place of the list and the rail.
        val rail = openRail?.takeIf { !panelOpen || keepsList }
        val detail = current == HomeSection.Agents &&
            (selection.creating || selection.chatId != null || selection.managingProjects || selection.projectPage != null)
        val projectsShown = current == HomeSection.Agents && selection.managingProjects &&
            selection.projectPage == null && selection.chatId == null && !selection.creating
        val homeBarVisible = !wide && !WindowInsets.isImeVisible &&
            (!detail || projectsShown) && !(hidesTabs && current == HomeSection.Workspaces)
        val railRoom = WindowInsets(top = 8.dp, bottom = 8.dp)
        val insets = if (wide) WindowInsets.safeDrawing.union(railRoom)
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
        val railStyle = rail?.let { railLabelStyle(tabs, it) }
        val figure = if (railStyle == null || WindowInsets.isImeVisible) null else with(LocalDensity.current) {
            // Without the keyboard, whose every step would compose all of this again.
            val edges = WindowInsets.systemBars.union(WindowInsets.displayCutout).union(railRoom)
            railFigure(maxHeight, edges.getTop(this).toDp(), edges.getBottom(this).toDp(),
                buttons = WindowInsets.tappableElement.getBottom(this).toDp(),
                content = railContent(tabs.size, railStyle.lineHeight.toDp()), needsYou = needsYou > 0)
        }
        val motion = if (figure != null) rememberFigureMotion(needsYou > 0) else null
        val place = selection.place.takeIf { wide && selection.tab != null }
        val placeList = place?.let {
            PlaceList(selection.listBeside, { page -> selection.takeRoom(current, page) }, if (place == selection.tab) null else ({
                CompositionLocalProvider(LocalPlaceList provides null, LocalListAlone provides true) {
                    when (place) {
                        HomeTab.Workspaces -> workspaces?.invoke(workspaceList, width)
                        HomeTab.Automate -> settings?.invoke(settingsScroll, width)
                        else -> agentsList(place)
                    }
                }
            }))
        }
        if (rail != null) Box(Modifier.background(CoderTheme.colors.surfaceSecondary)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Start)).width(rail).fillMaxHeight())
        Row(Modifier.fillMaxSize().windowInsetsPadding(insets)) {
            if (rail != null && railStyle != null) {
                HomeRail(tabs, selection.place, needsYou, railStyle, motion, widths::toggleRail, ::select, Modifier.width(rail))
            }
            Column(Modifier.weight(1f)) {
                val frame = if (wide) Modifier.consumeWindowInsets(WindowInsets(top = headerRoom)) else Modifier
                // One place for both layouts, or a resize across the breakpoint loses the state of the page.
                CompositionLocalProvider(
                    LocalPageAccount provides if (wide) noPageAccount else account,
                    LocalPlaceList provides placeList,
                    LocalFitsTrio provides fitsTrio,
                    LocalWideHeader provides if (wide) WideHeader(widths::toggleRail.takeUnless { widths.railOpen }, onSearch) else null,
                ) {
                    BackReveal(listOf(selection.section, selection.chatId, selection.creating,
                        selection.managingProjects, selection.projectPage), back,
                        animate = selection.backToChats && (!wide || !detail),
                        modifier = Modifier.weight(1f).then(frame).clipToBounds(), destination = {
                            Column(Modifier.fillMaxSize()) {
                                Box(Modifier.weight(1f)) { previewChats(width) }
                                if (!wide && detail && !projectsShown) bottomBar(false)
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
            if (wide) column()
        }
        if (figure != null && motion != null) RailFigure(figure, motion)
    }
}
