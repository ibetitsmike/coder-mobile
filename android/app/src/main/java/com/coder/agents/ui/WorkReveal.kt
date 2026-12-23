package com.coder.agents.ui

import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.MotionDurationScale
import com.coder.agents.conversation.ThreadItem
import kotlin.coroutines.coroutineContext
import kotlin.math.exp

/** The header of an opened work block and the item to bring into view with it. */
internal data class OpenedWork(val header: Any, val end: Any)

/** The block with the key [opened] among its aliases, or null once it is closed or gone. */
internal fun List<ThreadItem>.openedWork(opened: String, active: Boolean): OpenedWork? {
    val index = indexOfFirst { it is ThreadItem.Row && it.expanded && opened in it.row.expansionKeys }
    if (index < 0) return null
    val after = drop(index + 1)
    // The newest work still grows, so what comes after it belongs in view too.
    val end = if (active && after.none { it is ThreadItem.Row && it.row.role == "user" }) threadEnd
        else (after.takeWhile { it is ThreadItem.Step }.lastOrNull() ?: this[index]).key
    return OpenedWork(this[index].key, end)
}

/** How far the list can move up to show [bottom], null while it is below the screen, before [top] would leave it. */
internal fun revealDistance(top: Int, bottom: Int?, viewportEnd: Int) =
    (if (bottom == null) top else minOf(top, bottom - viewportEnd)).coerceAtLeast(0)

private fun LazyListLayoutInfo.item(key: Any) = visibleItemsInfo.find { it.key == key }

internal fun LazyListLayoutInfo.distance(work: OpenedWork): Int {
    val header = item(work.header) ?: return 0
    return revealDistance(header.offset, item(work.end)?.let { it.offset + it.size }, viewportEndOffset)
}

/** Glides until all of the work shows or its header is at the top. New steps extend the way. */
internal suspend fun LazyListState.reveal(work: OpenedWork, largestStep: Float) = scroll {
    val still = coroutineContext[MotionDurationScale]?.scaleFactor == 0f
    var last = withFrameNanos { it }
    while (true) {
        val left = layoutInfo.distance(work)
        if (left == 0) break
        val now = if (still) last else withFrameNanos { it }
        val share = if (still) 1f else 1 - exp(-(now - last) / glideNanos)
        last = now
        // The end is not measured until it is on screen, and a large step could pass it.
        if (scrollBy((left * share).coerceIn(1f, largestStep)) == 0f) break
    }
}

private const val glideNanos = 80_000_000f
