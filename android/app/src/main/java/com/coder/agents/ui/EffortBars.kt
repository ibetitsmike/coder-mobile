package com.coder.agents.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderTheme

private const val barCount = 4

/** How many of the four bars [effort] fills, by its place in the model's list. None for "none" (iOS EffortBars). */
internal fun effortBars(effort: String, efforts: List<String>): Int {
    val index = efforts.indexOf(effort)
    if (effort == "none" || index < 0) return 0
    return ((index + 1) * barCount + efforts.size - 1) / efforts.size
}

@Composable
internal fun EffortBars(filled: Int) {
    val color = CoderTheme.colors.contentPrimary
    Canvas(Modifier.size(14.dp, 12.dp)) {
        val gap = 1.5.dp.toPx()
        val width = (size.width - gap * (barCount - 1)) / barCount
        for (index in 0 until barCount) {
            val height = size.height * (0.4f + 0.2f * index)
            drawRoundRect(color, Offset(index * (width + gap), size.height - height), Size(width, height), CornerRadius(1.dp.toPx()),
                alpha = if (index < filled) 1f else 0.3f)
        }
    }
}
