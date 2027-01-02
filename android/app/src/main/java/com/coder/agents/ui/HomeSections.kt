package com.coder.agents.ui

import android.animation.ValueAnimator
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/** The room above a screen's header. Beside the rail the header needs none. */
private val headerRoom = 44.dp
private const val railSlide = 300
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
        val fullRail = if (wide) railWidth(width, with(LocalDensity.current) { CoderTheme.type.label.fontSize.toDp() }) else null
        val openRail = fullRail?.takeIf { widths.railOpen }
        val fold = if (wide) separatingFold() else null
        val sides = WindowInsets.systemBars.union(WindowInsets.displayCutout).asPaddingValues()
        val body = width - sides.calculateLeftPadding(LayoutDirection.Ltr) - sides.calculateRightPadding(LayoutDirection.Ltr) -
            (openRail ?: 0.dp) - sideColumnWidth
        val fitsTrio = wide && fold == null && fitsThreePanes(body)
        val keepsList = fitsTrio && !widths.listHidden && !(panelOpen && widths.panelFull)
        SideEffect { widths.keepsList = keepsList }
        // In a smaller window, and at full size, the panel takes the place of the list and the rail.
        val railFits = !panelOpen || keepsList
        // How much of the rail shows. The chat gets its new width at once and then only moves. A fold that separates
        // the panes keeps its place, so nothing moves there.
        val slide = remember(widths) { Animatable(if (widths.railOpen) 1f else 0f) }
        val slides = wide && railFits && fold == null && ValueAnimator.areAnimatorsEnabled()
        LaunchedEffect(slide, widths.railOpen, slides) {
            val end = if (widths.railOpen) 1f else 0f
            if (slides) slide.animateTo(end, tween(railSlide, easing = LinearOutSlowInEasing)) else slide.snapTo(end)
        }
        val leaves by remember(slide) { derivedStateOf { slide.value > 0f } }
        val arrived by remember(slide) { derivedStateOf { slide.value > 0.95f } }
        val moves by remember(slide) { derivedStateOf { slide.value != if (widths.railOpen) 1f else 0f } }
        val moving = slides && moves
        val rail = fullRail?.takeIf { railFits && (widths.railOpen || slides && leaves) }
        val shown = { if (moving) slide.value else if (widths.railOpen) 1f else 0f }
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
        // The figure stands up when the user opens the rail, and not when the rail only comes back.
        var stood by rememberSaveable { mutableStateOf(false) }
        val stands = widths.railOpen && (arrived || !slides)
        val motion = if (figure != null) rememberFigureMotion(needsYou > 0, moves = stands, standing = stood) else null
        SideEffect { if (!widths.railOpen) stood = false else if (figure != null && stands) stood = true }
        if (motion != null) LaunchedEffect(motion, widths.railOpen) {
            if (!widths.railOpen) motion.pose.animateTo(0f, tween(railSlide))
        }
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
        if (rail != null) Box(Modifier.slideOut(shown).background(CoderTheme.colors.surfaceSecondary)
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Start)).width(rail).fillMaxHeight())
        Row(Modifier.fillMaxSize().windowInsetsPadding(insets)) {
            if (rail != null && railStyle != null) {
                HomeRail(tabs, selection.place, needsYou, railStyle, motion, { if (widths.railOpen) widths.toggleRail() }, ::select,
                    Modifier.railPlace(rail, widths.railOpen, shown))
            }
            Column(Modifier.weight(1f).then(if (moving && rail != null) Modifier.besideRail(rail, widths.railOpen, shown) else Modifier)) {
                val frame = if (wide) Modifier.consumeWindowInsets(WindowInsets(top = headerRoom)) else Modifier
                // One place for both layouts, or a resize across the breakpoint loses the state of the page.
                CompositionLocalProvider(
                    LocalPageAccount provides if (wide) noPageAccount else account,
                    LocalPlaceList provides placeList,
                    LocalFitsTrio provides fitsTrio,
                    LocalRailMove provides if (moving && rail != null) {
                        if (widths.railOpen) RailMove(rail) { 1f - shown() } else RailMove(-rail, shown)
                    } else null,
                    LocalWideHeader provides if (wide) WideHeader(
                        ({ if (!widths.railOpen) widths.toggleRail() }).takeIf { !widths.railOpen || moving }, onSearch) { 1f - shown() } else null,
                ) {
                    BackReveal(listOf(selection.section, selection.chatId, selection.creating,
                        selection.managingProjects, selection.projectPage), back,
                        animate = selection.backToChats && (!wide || !detail),
                        // While the rail moves, the column's edge cuts the page instead.
                        modifier = Modifier.weight(1f).then(frame).then(if (moving) Modifier else Modifier.clipToBounds()), destination = {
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
        if (figure != null && motion != null && rail != null) Box(Modifier.offset { IntOffset(((shown() - 1f) * rail.toPx()).roundToInt(), 0) }) {
            RailFigure(figure, motion)
        }
    }
}

/** Out of the window at the start by what [shown] leaves of the own width. */
private fun Modifier.slideOut(shown: () -> Float) = layout { measurable, constraints ->
    val content = measurable.measure(constraints)
    layout(content.width, content.height) { content.placeRelative(((shown() - 1f) * content.width).roundToInt(), 0) }
}

/** The rail at its full [width], which takes no room from the page while it leaves. */
private fun Modifier.railPlace(width: Dp, open: Boolean, shown: () -> Float) = layout { measurable, constraints ->
    val full = width.roundToPx()
    val content = measurable.measure(constraints.copy(minWidth = full, maxWidth = full))
    layout(if (open) full else 0, content.height) { content.placeRelative(((shown() - 1f) * full).roundToInt(), 0) }
}

/** The page moves with the edge of the rail, and ends at the column as before. */
private fun Modifier.besideRail(width: Dp, open: Boolean, shown: () -> Float) = drawWithContent {
    val rail = width.toPx()
    val rtl = layoutDirection == LayoutDirection.Rtl
    clipRect(left = if (rtl) 0f else -rail, right = if (rtl) size.width + rail else size.width) { this@drawWithContent.drawContent() }
}.offset { IntOffset(((if (open) shown() - 1f else shown()) * width.toPx()).roundToInt(), 0) }
