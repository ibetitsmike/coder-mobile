package com.coder.agents.ui

import androidx.activity.BackEventCompat
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.FloatState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderTheme
import kotlin.coroutines.coroutineContext

// Measure a preview independently so cancelling cannot move the actual list.
@Composable
internal fun LazyListState.previewCopy() = remember(this) {
    LazyListState(firstVisibleItemIndex, firstVisibleItemScrollOffset)
}

@Composable
internal fun rememberBackProgress(visit: Any?, onBack: (() -> Unit)?, animate: Boolean = true): FloatState {
    val progress = remember(visit) { mutableFloatStateOf(0f) }
    val current by rememberUpdatedState(progress)
    PredictiveBackHandler(enabled = onBack != null) { events ->
        val preview = animate && coroutineContext[MotionDurationScale]?.scaleFactor != 0f
        try {
            events.collect { event ->
                if (preview) progress.floatValue = when (event.swipeEdge) {
                    BackEventCompat.EDGE_LEFT -> event.progress
                    BackEventCompat.EDGE_RIGHT -> -event.progress
                    else -> 0f
                }
            }
            // A shortcut or notification can replace the visit before the gesture completes.
            if (current === progress) onBack?.invoke()
        } finally {
            progress.floatValue = 0f
        }
    }
    return progress
}

@Composable
internal fun BackReveal(
    visit: Any?,
    onBack: (() -> Unit)?,
    animate: Boolean,
    modifier: Modifier = Modifier,
    destination: (@Composable () -> Unit)? = null,
    content: @Composable (Modifier) -> Unit,
) {
    val progress = rememberBackProgress(visit, onBack, animate)
    val moving by remember(progress) { derivedStateOf { progress.floatValue != 0f } }
    Box(modifier) {
        val frame = Modifier.fillMaxSize()
        val foreground = if (moving && animate) {
            // Keep input on the foreground until the gesture commits.
            if (destination != null) Box(frame.clearAndSetSemantics {}.focusProperties { canFocus = false }.pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() }
                }
            }) { destination() }
            frame.graphicsLayer {
                translationX = size.width * progress.floatValue
                shadowElevation = 8.dp.toPx()
            }.background(CoderTheme.colors.surfacePrimary)
        } else frame
        content(foreground)
    }
}
