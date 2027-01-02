package com.coder.agents.ui

import android.graphics.BlurMaskFilter
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.core.graphics.withTranslation
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme

// In tenths of a dp, from the point (17, 17.05) of the frame.
private val side = listOf(Offset(2.64f, 68.76f), Offset(42.24f, 43.39f), Offset(115.81f, 592.49f), Offset(73.57f, 598.14f))
private val front = listOf(Offset(42.24f, 43.39f), Offset(366.07f, 0f), Offset(439.63f, 549.1f), Offset(115.81f, 592.49f))
private val leftEye = listOf(Offset(170.4f, 90.71f), Offset(219.68f, 84.11f), Offset(232.89f, 182.66f), Offset(183.61f, 189.27f))
private val rightEye = listOf(Offset(261.92f, 78.45f), Offset(311.2f, 71.85f), Offset(324.4f, 170.4f), Offset(275.12f, 177f))

/** The standing figure. Its feet are below the frame. Kept for a logo, so nothing shows it yet. */
@Composable
internal fun CoderFigure(modifier: Modifier = Modifier) {
    val colors = CoderTheme.colors
    Canvas(modifier.size(96.dp, 72.dp).clearAndSetSemantics {}.drawWithCache {
        val density = density
        val dark = colors == CoderDarkPalette
        fun path(points: List<Offset>) = Path().apply {
            points.forEachIndexed { index, point ->
                val x = (point.x * 0.1f + 17f) * density
                val y = (point.y * 0.1f + 17.05f) * density
                if (index == 0) moveTo(x, y) else lineTo(x, y)
            }
            close()
        }
        fun fill(color: Color) = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color.toArgb() }
        fun glow(sigma: Float, alpha: Float) = fill((if (dark) Color.White else Color.Black).copy(alpha = alpha)).apply {
            maskFilter = BlurMaskFilter((sigma * density - 0.5f) / 0.57735f, BlurMaskFilter.Blur.NORMAL)
        }
        val body = listOf(path(side), path(front))
        val eyes = listOf(path(leftEye), path(rightEye))
        val nearGlow = glow(5f, if (dark) 0.20f else 0.10f)
        val farGlow = glow(25f, if (dark) 0.25f else 0.12f)
        val fills = listOf(fill(if (dark) Color(0xFF171717) else Color(0xFF3F3F46)), fill(Color.Black))
        val white = fill(Color.White)
        onDrawBehind {
            val canvas = drawContext.canvas.nativeCanvas
            canvas.withTranslation(-3f * density, 0f) { body.forEach { drawPath(it, nearGlow) } }
            canvas.withTranslation(-14f * density, -10f * density) { body.forEach { drawPath(it, farGlow) } }
            body.zip(fills).forEach { (shape, paint) -> canvas.drawPath(shape, paint) }
            eyes.forEach { canvas.drawPath(it, white) }
        }
    }) {}
}
