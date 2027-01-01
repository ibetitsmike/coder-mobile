package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

private val railMinWidth = 88.dp
private val railEndInset = 16.dp
private val railEndInsetMin = 4.dp
internal val railThreshold = 600.dp
private val paneGap = 12.dp
private val paneMinWidth = 220.dp
private val chatMinWidth = 340.dp

internal data class PaneHinge(val start: Dp, val end: Dp, val horizontal: Boolean)
/** [range] is null where a fold decides the split. */
internal data class PaneSplit(val first: Dp, val gap: Dp, val stacked: Boolean = false, val range: ClosedRange<Dp>? = null)

internal data class RailMetrics(val width: Dp, val endInset: Dp)

internal fun railLayout(windowWidth: Dp, label: Dp): RailMetrics {
    // The widest label, Automations, measures 5.93 em in Geist Medium.
    val desired = (label * 6 + 8.dp).coerceAtLeast(railMinWidth)
    val paneSpace = paneMinWidth * 2 + paneGap
    val endInset = (windowWidth - paneSpace - desired).coerceIn(railEndInsetMin, railEndInset)
    val width = desired.coerceAtMost(windowWidth - paneSpace - endInset).coerceAtLeast(railMinWidth)
    return RailMetrics(width, endInset)
}

// As the figure of the closed Duo when its bar stepped aside (BottomBar.swift).
internal const val peekScale = 1.05f
private val peekStart = 2.dp
private val peekSink = 26.dp

/**
 * The figure that looks over the window's bottom edge. [start] is where its frame begins and [sink] how far
 * the frame goes below the edge. The body, the part that shows, begins at [bodyStart] and ends at the edge.
 */
internal data class FigurePlace(val start: Dp, val sink: Dp, val bodyStart: Dp, val bodyWidth: Dp, val bodyHeight: Dp)

/**
 * Null where the rail's own [content] needs the room. [top] and [bottom] are the rail's insets, and [buttons]
 * is the height of the system's buttons, which the figure stands on because they take the taps.
 */
internal fun railFigure(windowHeight: Dp, top: Dp, bottom: Dp, buttons: Dp, content: Dp, needsYou: Boolean): FigurePlace? {
    fun height(risen: Boolean) = (figureFrame.height - figureBody(risen).top.dp) * peekScale - peekSink
    // Always with the room to rise, or the figure would leave when a chat needs the user.
    if (windowHeight - top - content < maxOf(bottom, buttons + height(risen = true))) return null
    val body = figureBody(needsYou)
    return FigurePlace(peekStart, peekSink, peekStart + body.left.dp * peekScale, body.width.dp * peekScale, height(needsYou))
}

internal fun paneSplit(
    windowWidth: Dp,
    bodyWidth: Dp,
    bodyHeight: Dp,
    panel: Boolean,
    keyboard: Boolean,
    hinge: PaneHinge?,
    chosen: Dp? = null,
): PaneSplit? {
    if (windowWidth < railThreshold) return null
    val space = bodyWidth - paneGap
    if (space < paneMinWidth * 2) return null
    val split = if (hinge != null) {
        val extent = if (hinge.horizontal) bodyHeight else bodyWidth
        if (hinge.start < 160.dp || extent - hinge.end < 160.dp) return null
        PaneSplit(hinge.start - paneGap / 2, hinge.end - hinge.start + paneGap, hinge.horizontal)
    } else {
        val largest = if (panel) space - paneMinWidth else (space - chatMinWidth).coerceAtLeast(paneMinWidth)
        val first = chosen?.coerceIn(paneMinWidth, largest) ?: minOf(if (panel) 380.dp else 336.dp, largest)
        PaneSplit(first, paneGap, range = paneMinWidth..largest)
    }
    val chatWidth = when {
        split.stacked -> bodyWidth
        panel -> split.first
        else -> bodyWidth - split.first - split.gap
    }
    return split.takeUnless { keyboard && windowWidth < 840.dp && chatWidth < 360.dp }
}
