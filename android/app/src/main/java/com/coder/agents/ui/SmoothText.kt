package com.coder.agents.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.MotionDurationScale
import java.text.BreakIterator
import java.util.Locale

// ChatConversation/SmoothText.ts budgets UTF-16 units, not tokens or frames.
internal class SmoothText {
    private var budget = 0.0
    var visible = 0
        private set

    fun update(length: Int, animate: Boolean) {
        if (!animate || visible > length) {
            visible = length
            budget = 0.0
        } else if (length - visible > 120) {
            visible = length - 120
            budget = 0.0
        }
    }

    fun tick(length: Int, elapsedMillis: Double) {
        if (elapsedMillis <= 0 || length <= visible) return
        val pressure = ((length - visible) / 180.0).coerceAtMost(1.0)
        val rate = 72.0 + pressure * (420.0 - 72.0)
        budget += rate * (elapsedMillis.coerceAtMost(100.0) / 1000.0)
        val reveal = budget.toInt().coerceAtMost(48)
        visible = (visible + reveal).coerceAtMost(length)
        budget -= reveal
    }
}

@Composable
internal fun <T> rememberRenderedText(
    text: String,
    streaming: Boolean,
    initial: T,
    vararg keys: Any?,
    smooth: Boolean = true,
    render: suspend (String) -> T,
): State<T> {
    val source = if (streaming) rememberUpdatedState(text) else null
    val animate = streaming && smooth && !touchExplorationEnabled()
    val reveal = if (streaming) remember { SmoothText() } else null
    return produceState(initial, source ?: text, animate, *keys) {
        if (source == null || reveal == null) value = render(text)
        else renderLiveText(source, reveal, animate && coroutineContext[MotionDurationScale]?.scaleFactor != 0f) {
            value = render(it)
        }
    }
}

internal suspend fun renderLiveText(
    source: State<String>,
    reveal: SmoothText,
    animate: Boolean,
    render: suspend (String) -> Unit,
) {
    if (!animate) {
        snapshotFlow { source.value }.collect {
            reveal.update(it.length, false)
            render(it)
        }
        return
    }
    val breaks = BreakIterator.getCharacterInstance(Locale.ROOT)
    var previous = ""
    var painted = ""
    // The reducer already appends every chunk. Keep only its newest snapshot and
    // drain the unpainted suffix, with at most one Markdown render in flight.
    snapshotFlow { source.value }.collect {
        var lastFrame: Long? = null
        var elapsedMillis = 0.0
        while (true) {
            val text = source.value
            reveal.update(text.length, true)
            reveal.tick(text.length, elapsedMillis)
            if (previous !== text) {
                breaks.setText(text)
                previous = text
            }
            val end = if (reveal.visible == 0 || reveal.visible == text.length) reveal.visible
                else breaks.preceding(reveal.visible + 1)
            val prefix = text.substring(0, end)
            if (prefix != painted) {
                render(prefix)
                painted = prefix
            }
            if (end == text.length && text === source.value) break
            val frame = withFrameNanos { it }
            lastFrame?.let { elapsedMillis = (frame - it) / 1_000_000.0 }
            lastFrame = frame
        }
    }
}
