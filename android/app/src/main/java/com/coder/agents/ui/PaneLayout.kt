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
