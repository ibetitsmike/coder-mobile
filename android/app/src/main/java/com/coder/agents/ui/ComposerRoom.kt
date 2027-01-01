package com.coder.agents.ui

import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

internal val smallestCard = 96.dp
internal val chatHeader = 64.dp

/** One line of text with the controls and the padding of the composer. */
internal fun Density.composerRoom() = 72.dp + maxOf(editorHeight, 23.sp.toDp() + 16.dp)

/**
 * What stands above the composer is measured first. While the user [writes] it leaves when
 * its [smallest] height and one line of text do not both fit. It stays composed, so an
 * answer that was begun is kept.
 */
internal fun Modifier.givesWay(writes: Boolean, smallest: Dp) = layout { content, constraints ->
    if (writes && constraints.hasBoundedHeight && constraints.maxHeight < (composerRoom() + smallest).roundToPx()) {
        return@layout layout(0, 0) {}
    }
    val placed = content.measure(constraints)
    layout(placed.width, placed.height) { placed.place(0, 0) }
}
