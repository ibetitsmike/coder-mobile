package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

private val railMinWidth = 88.dp
internal val sideColumnWidth = 56.dp
internal val railThreshold = 600.dp
private val paneGap = 12.dp
private val paneMinWidth = 220.dp
private val chatMinWidth = 340.dp
private val trioMinWidth = 360.dp

internal data class PaneHinge(val start: Dp, val end: Dp, val horizontal: Boolean)
/** [range] is null where a fold decides the split. */
internal data class PaneSplit(val first: Dp, val gap: Dp, val stacked: Boolean = false, val range: ClosedRange<Dp>? = null)

/** The rail keeps room for two panes and the column at the end. */
internal fun railWidth(windowWidth: Dp, label: Dp): Dp {
    // The widest label, Automations, measures 5.93 em in Geist Medium.
    val desired = (label * 6 + 8.dp).coerceAtLeast(railMinWidth)
    return desired.coerceAtMost(windowWidth - paneMinWidth * 2 - paneGap - sideColumnWidth).coerceAtLeast(railMinWidth)
}

// Larger than in the phone's bar. The left side is just past the window's edge, and both eyes are well in view.
internal const val peekScale = 1.4f
private val peekStart = (-26).dp
private val peekSink = 21.dp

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
    val bodyStart = (peekStart + body.left.dp * peekScale).coerceAtLeast(0.dp)
    return FigurePlace(peekStart, peekSink, bodyStart, peekStart + body.right.dp * peekScale - bodyStart, height(needsYou))
}

/** List, chat and panel beside each other. The ranges are those of the two handles. */
internal data class PaneTrio(val list: Dp, val chat: Dp, val gap: Dp, val listRange: ClosedRange<Dp>, val chatRange: ClosedRange<Dp>)

internal fun fitsThreePanes(bodyWidth: Dp): Boolean = bodyWidth >= trioMinWidth * 3 + paneGap * 2

internal fun paneTrio(bodyWidth: Dp, list: Dp?, chat: Dp?): PaneTrio {
    val space = bodyWidth - paneGap * 2
    val first = (list ?: trioMinWidth).coerceIn(trioMinWidth, space - trioMinWidth * 2)
    val second = (chat ?: ((space - first) / 2)).coerceIn(trioMinWidth, space - first - trioMinWidth)
    return PaneTrio(first, second, paneGap, trioMinWidth..space - second - trioMinWidth, trioMinWidth..space - first - trioMinWidth)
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
        // The panel gets the larger part, unless the user chose otherwise.
        val first = (chosen ?: if (panel) minOf(380.dp, space * 0.45f) else 336.dp).coerceIn(paneMinWidth, largest)
        PaneSplit(first, paneGap, range = paneMinWidth..largest)
    }
    val chatWidth = when {
        split.stacked -> bodyWidth
        panel -> split.first
        else -> bodyWidth - split.first - split.gap
    }
    return split.takeUnless { keyboard && windowWidth < 840.dp && chatWidth < 360.dp }
}
