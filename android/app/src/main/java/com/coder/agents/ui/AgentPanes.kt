package com.coder.agents.ui

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.roundToInt

/** Brings back the list that Ctrl-Alt-S hid beside a chat. */
internal val LocalShowList = compositionLocalOf<(() -> Unit)?> { null }

/**
 * The list of the chosen place. [content] is null when the page beside it belongs to the same place and brings its own
 * list. [beside] is whether a list also stands beside a page that took the whole room, which [onWhole] gets.
 */
internal class PlaceList(val beside: Boolean, val onWhole: (Any?) -> Unit, val content: (@Composable () -> Unit)?)

internal val LocalPlaceList = compositionLocalOf<PlaceList?> { null }

/** Whether a screen shows its list alone, beside a page of another screen. */
internal val LocalListAlone = compositionLocalOf { false }

/** The rail moves, before which the panes had [more] room together. [left] is the part of the way that is not done yet. */
internal class RailMove(val more: Dp, val left: () -> Float)

internal val LocalRailMove = compositionLocalOf<RailMove?> { null }

/** Changes the width on each frame, from [more] than the own one. */
private fun Modifier.widthFrom(more: Dp, left: () -> Float) = layout { measurable, constraints ->
    val width = ((constraints.maxWidth + more.toPx() * left()).roundToInt()).coerceAtLeast(0)
    val content = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
    layout(constraints.maxWidth, content.height) { content.placeRelative(0, 0) }
}

/** Whether the window has room for a list, a chat and its panel. */
internal val LocalFitsTrio = compositionLocalOf { false }

/** Measured as before, so that it is unchanged when it comes back, but neither drawn nor in reach. */
private fun Modifier.outOfReach(hidden: Boolean) = if (!hidden) this else layout { measurable, constraints ->
    val content = measurable.measure(constraints)
    layout(content.width, content.height) {}
}

/** Whether [page] has the whole room, which it takes when it opens and keeps until the user chooses a place. Null is no such page. */
@Composable
internal fun takesWholeRoom(page: Any?): Boolean {
    val places by rememberUpdatedState(LocalPlaceList.current)
    LaunchedEffect(page) { places?.onWhole?.invoke(page) }
    return page != null && places?.beside != true
}

@Composable
internal fun ShowListButton(onClick: () -> Unit) {
    IconButton(onClick = onClick) { Icon(painterResource(R.drawable.ic_chat_list), stringResource(R.string.pane_show_list)) }
}

/** The way out of a page in a pane: the hidden list comes back, or Back. Beside the list there is nothing to leave. */
@Composable
internal fun PaneBackButton(beside: Boolean, onBack: () -> Unit) {
    val showList = LocalShowList.current
    when {
        showList != null -> ShowListButton(showList)
        beside -> Spacer(Modifier.width(8.dp))
        else -> BackButton(onBack)
    }
}

/** What the page's pane says while nothing in the list is chosen. */
@Composable
internal fun EmptyPane(text: Int) {
    Box(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.Center) {
        Text(stringResource(text), color = CoderTheme.colors.contentSecondary, style = CoderTheme.type.body)
    }
}

@Composable
internal fun separatingFold(): FoldingFeature? {
    val activity = LocalActivity.current ?: return null
    val info by remember(activity) {
        WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity)
    }.collectAsState(null)
    return info?.displayFeatures?.filterIsInstance<FoldingFeature>()?.firstOrNull { it.isSeparating }
}

@Composable
private fun FoldingFeature.relativeTo(offset: Offset, width: Dp): PaneHinge {
    val rect = bounds
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    return with(LocalDensity.current) {
        if (orientation == FoldingFeature.Orientation.HORIZONTAL) {
            PaneHinge((rect.top - offset.y).toDp(), (rect.bottom - offset.y).toDp(), true)
        } else {
            val left = (rect.left - offset.x).toDp()
            val right = (rect.right - offset.x).toDp()
            if (rtl) PaneHinge(width - right, width - left, false) else PaneHinge(left, right, false)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun AgentPanes(
    width: Dp,
    selected: Boolean,
    list: @Composable (Boolean) -> Unit,
    chat: @Composable (Boolean) -> Unit,
    panel: (@Composable (Boolean) -> Unit)? = null,
    onAutoOpenLayout: ((Boolean, Boolean) -> Unit)? = null,
    whole: Boolean = false,
    // The panel takes the room of the list and the chat.
    full: Boolean = false,
) {
    if (LocalListAlone.current) return list(true)
    val placeList = LocalPlaceList.current?.content
    val rail = width >= railThreshold
    val fold = if (rail) separatingFold() else null
    var position by remember { mutableStateOf(Offset.Zero) }
    val track = if (fold == null) Modifier else Modifier.onGloballyPositioned { position = it.positionInWindow() }
    BoxWithConstraints(Modifier.fillMaxSize().then(track)) {
        val hinge = fold?.relativeTo(position, maxWidth)
        val open = panel != null
        var chatFocused by remember { mutableStateOf(false) }
        var panelFocused by remember { mutableStateOf(false) }
        val keyboard = WindowInsets.isImeVisible && chatFocused
        val panelKeyboard = open && WindowInsets.isImeVisible && panelFocused
        val widths = LocalPaneWidths.current
        val fits = LocalFitsTrio.current && fitsThreePanes(maxWidth)
        val trio = if (open && selected && fits && !widths.listHidden) paneTrio(maxWidth, widths[false], widths[true]) else null
        // A chat and its panel both stay above the keyboard.
        val fitted = paneSplit(width, maxWidth, maxHeight, open, keyboard && !open, hinge, widths[open])
        val hidden = fitted != null && selected && !open && (whole || widths.listHidden)
        val split = fitted.takeUnless { hidden }
        val beside = selected && (if (open) split != null else
            paneSplit(width, maxWidth, maxHeight, true, keyboard, hinge, widths[true]) != null)
        SideEffect { onAutoOpenLayout?.invoke(beside, panelKeyboard) }
        KeyShortcuts {
            if (it != KeyShortcut.ToggleList || !selected || open && (full || !fits) || whole || fitted == null) return@KeyShortcuts false
            widths.toggleList()
            true
        }
        val shape = RoundedCornerShape(24.dp)
        val colors = CoderTheme.colors
        fun side(first: Boolean): Modifier = when {
            split == null -> Modifier.fillMaxSize()
            split.stacked && first -> Modifier.fillMaxWidth().height(split.first)
            split.stacked -> Modifier.fillMaxSize().padding(top = split.first + split.gap)
            first -> Modifier.fillMaxHeight().width(split.first)
            else -> Modifier.fillMaxSize().padding(start = split.first + split.gap)
        }
        val covered = open && full && split != null
        // While the rail moves, each pane goes straight from where it was. Only the list changes its width on the way.
        val move = LocalRailMove.current
        val before = move?.let { maxWidth + it.more }
        val trioBefore = before?.takeIf { trio != null && fitsThreePanes(it) }?.let { paneTrio(it, widths[false], widths[true]) }
        val splitBefore = before?.takeIf { !open }?.let { paneSplit(width, it, maxHeight, false, keyboard, hinge, widths[false]) }
        val firstMore = if (trio != null) trioBefore?.let { it.list - trio.list } else splitBefore?.let { it.first - (split?.first ?: return@let null) }
        val panelMore = trioBefore?.let { it.list + it.chat - trio!!.list - trio.chat }
        fun from(more: Dp?) = if (move == null || more == null) Modifier
            else Modifier.offset { IntOffset((more.toPx() * move.left()).roundToInt(), 0) }
        val listSide = (if (trio != null) Modifier.fillMaxHeight().width(trio.list) else side(true))
            .then(if (move == null || firstMore == null) Modifier else Modifier.widthFrom(firstMore, move.left))
        if (!selected || trio != null || split != null && !open) Box(Modifier.outOfReach(covered).then(listSide)) {
            if (placeList != null) placeList() else list(rail)
        }
        if (split != null && (!open || trio != null && !covered)) {
            val middle = (trio?.list ?: split.first) + split.gap / 2
            Box(from(firstMore).then(if (split.stacked) Modifier.padding(top = middle).fillMaxWidth().height(1.dp)
                else Modifier.padding(start = middle).fillMaxHeight().width(1.dp)).background(colors.borderDefault))
        }
        if (selected || split != null) {
            val chatSide = if (trio != null) Modifier.padding(start = trio.list + trio.gap).fillMaxHeight().width(trio.chat) else side(open)
            Box(from(firstMore).outOfReach(covered).then(chatSide).onFocusChanged { chatFocused = it.hasFocus }.focusGroup()) {
                CompositionLocalProvider(LocalShowList provides if (hidden && !whole) widths::toggleList else null) { chat(split != null) }
            }
        }
        if (panel != null) {
            val state = rememberSaveableStateHolder()
            if (!(rail && split == null && keyboard)) state.SaveableStateProvider("git") {
                val panelSide = when {
                    covered -> Modifier.fillMaxSize()
                    trio != null -> Modifier.fillMaxSize().padding(start = trio.list + trio.chat + trio.gap * 2)
                    else -> side(false)
                }
                Box((if (split == null) Modifier else from(panelMore).then(panelSide).clip(shape).background(colors.surfaceSecondary)
                    .border(1.dp, colors.borderDefault, shape).padding(1.dp))
                    .onFocusChanged { panelFocused = it.hasFocus }) { panel(split != null) }
            }
        }
        @Composable
        fun handle(panel: Boolean, width: Dp, range: ClosedRange<Dp>, middle: Dp, more: Dp?) = key(panel) {
            PaneHandle(width, range, { widths[panel] = it }, widths::save,
                Modifier.align(Alignment.CenterStart).then(from(more)).offset(x = middle - 24.dp))
        }
        if (trio != null && !covered) {
            handle(false, trio.list, trio.listRange, trio.list + trio.gap / 2, firstMore)
            handle(true, trio.chat, trio.chatRange, trio.list + trio.gap * 1.5f + trio.chat, panelMore)
        } else if (split?.range != null && !covered) handle(open, split.first, split.range, split.first + split.gap / 2, firstMore)
    }
}
