package com.coder.agents.ui

import android.animation.ValueAnimator
import androidx.compose.animation.core.withInfiniteAnimationFrameMillis
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.InspectorInfo
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

private const val sweepMillis = 2_000L
private const val bandWidth = 0.6f

// The band's left edge in label widths. Its center goes from a quarter before
// the label to a quarter after it (iOS ShimmerBand).
internal fun shimmerOffset(millis: Long) = 1.5f * (millis % sweepMillis) / sweepMillis - 0.25f - bandWidth / 2

// A band of the page color sweeps across a running label (DECISIONS P32). A
// frame only redraws the band: no recomposition, no layout, and the inner
// layer keeps the text's drawing.
@Composable
internal fun Modifier.shimmer(active: Boolean): Modifier {
    if (!active || !ValueAnimator.areAnimatorsEnabled()) return this
    return graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen)
        .then(ShimmerElement(CoderTheme.colors.surfacePrimary)).graphicsLayer()
}

private data class ShimmerElement(val color: Color) : ModifierNodeElement<ShimmerNode>() {
    override fun create() = ShimmerNode(color)
    override fun update(node: ShimmerNode) = node.recolor(color)
    override fun InspectorInfo.inspectableProperties() {
        name = "shimmer"
        properties["color"] = color
    }
}

private class ShimmerNode(private var color: Color) : Modifier.Node(), DrawModifierNode {
    // The frame clock's time, so every band on screen is in phase.
    private var millis = 0L
    private var band: Brush? = null
    private var width = 0f

    fun recolor(next: Color) {
        color = next
        band = null
    }

    override fun onAttach() {
        coroutineScope.launch {
            while (true) {
                millis = withInfiniteAnimationFrameMillis { it }
                invalidateDraw()
            }
        }
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        val brush = band?.takeIf { width == size.width } ?: Brush.horizontalGradient(
            listOf(color.copy(alpha = 0f), color, color.copy(alpha = 0f)), endX = size.width * bandWidth).also {
            band = it
            width = size.width
        }
        translate(left = size.width * shimmerOffset(millis)) {
            drawRect(brush, Offset.Zero, Size(size.width * bandWidth, size.height), blendMode = BlendMode.SrcAtop)
        }
    }
}
