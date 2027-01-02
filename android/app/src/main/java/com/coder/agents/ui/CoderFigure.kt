package com.coder.agents.ui

import android.animation.ValueAnimator
import android.graphics.BlurMaskFilter
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.SpringSpec
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.core.graphics.withTranslation
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.random.Random
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

private data class FigureCorner(val a: Offset, val b: Offset)
private data class FigureShape(val corners: List<FigureCorner>)

internal val lookAtChats = 0.4f

internal fun lookAt(index: Int, tabs: Int): Float =
    lookAtChats + 0.6f * index / (tabs - 1).coerceAtLeast(1)

private val sideShape = FigureShape(listOf(
    FigureCorner(Offset(6f, 13.57f), Offset(2.64f, 68.76f)),
    FigureCorner(Offset(34f, 6f), Offset(42.24f, 43.39f)),
    FigureCorner(Offset(34f, 217f), Offset(115.81f, 592.49f)),
    FigureCorner(Offset(6f, 212f), Offset(73.57f, 598.14f)),
))
private val frontShape = FigureShape(listOf(
    FigureCorner(Offset(34f, 6f), Offset(42.24f, 43.39f)),
    FigureCorner(Offset(164f, 6f), Offset(366.07f, 0f)),
    FigureCorner(Offset(164f, 217f), Offset(439.63f, 549.1f)),
    FigureCorner(Offset(34f, 217f), Offset(115.81f, 592.49f)),
))
private val leftEyeShape = FigureShape(listOf(
    FigureCorner(Offset(84f, 37f), Offset(170.4f, 90.71f)),
    FigureCorner(Offset(103.07f, 37f), Offset(219.68f, 84.11f)),
    FigureCorner(Offset(103.07f, 75.14f), Offset(232.89f, 182.66f)),
    FigureCorner(Offset(84f, 75.14f), Offset(183.61f, 189.27f)),
))
private val rightEyeShape = FigureShape(listOf(
    FigureCorner(Offset(119.42f, 37f), Offset(261.92f, 78.45f)),
    FigureCorner(Offset(138.49f, 37f), Offset(311.2f, 71.85f)),
    FigureCorner(Offset(138.49f, 75.14f), Offset(324.4f, 170.4f)),
    FigureCorner(Offset(119.42f, 75.14f), Offset(275.12f, 177f)),
))

internal val figureFrame = DpSize(96.dp, 72.dp)

/** The standing figure inside [figureFrame], in dp. Its feet are below the frame. */
internal fun figureBody(risen: Boolean): Rect {
    val points = listOf(sideShape, frontShape).flatMap { it.points(pose = 1f, press = 0f, rise = if (risen) 1f else 0f, density = 1f) }
    return Rect(points.minOf { it.x }, points.minOf { it.y }, points.maxOf { it.x }, points.maxOf { it.y })
}

internal sealed interface FigureTap {
    data object Figure : FigureTap
    data class Tab(val look: Float) : FigureTap
}

internal class FigureMotionState(
    initialPose: Float = if (ValueAnimator.areAnimatorsEnabled()) 0f else 1f,
) {
    val pose = Animatable(initialPose)
    val press = Animatable(0f)
    val look = Animatable(0f)
    val rise = Animatable(0f)
    val open = Animatable(1f)
    val eyes = Mutex()
    val taps = Channel<FigureTap>(Channel.CONFLATED)

    suspend fun rest() {
        press.snapTo(0f)
        look.snapTo(0f)
        rise.snapTo(0f)
        eyes.withLock { open.snapTo(1f) }
    }
}

@Composable
internal fun rememberFigureMotion(
    needsYou: Boolean,
    moves: Boolean = true,
    /** The figure comes back in its final pose. */
    standing: Boolean = false,
): FigureMotionState {
    val motion = remember { if (standing) FigureMotionState(1f) else FigureMotionState() }
    val currentNeedsYou = rememberUpdatedState(needsYou)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle, moves) {
        if (!moves) return@LaunchedEffect
        var stand = !standing
        if (stand) motion.rest()
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            motion.press.snapTo(0f)
            motion.eyes.withLock { motion.open.snapTo(1f) }
            if (!ValueAnimator.areAnimatorsEnabled()) {
                motion.pose.snapTo(1f)
                snapshotFlow { currentNeedsYou.value }.collectLatest { needs ->
                    motion.rise.snapTo(if (needs) 1f else 0f)
                    motion.look.snapTo(if (needs) lookAtChats else 0f)
                }
            } else {
                val first = stand
                stand = true
                motion.move({ currentNeedsYou.value }, first)
            }
        }
    }
    return motion
}

private fun figureSpring(): SpringSpec<Float> = spring(
    dampingRatio = 0.72f,
    stiffness = (2 * PI / 0.65).pow(2).toFloat(),
)

internal suspend fun FigureMotionState.move(needsYou: () -> Boolean, stand: Boolean = true) {
    coroutineScope {
        if (stand) launch { standUp(this@move) }
        launch { blinkLoop(this@move) }
        launch {
            taps.receiveAsFlow().collectLatest { tap ->
                answer(this@move, tap, { if (needsYou()) lookAtChats else 0f })
            }
        }
        launch {
            var first = true
            snapshotFlow { needsYou() }.collectLatest { needs ->
                val shouldBlink = needs && !first
                first = false
                coroutineScope {
                    launch { rise.animateTo(if (needs) 1f else 0f, figureSpring()) }
                    launch { look.animateTo(if (needs) lookAtChats else 0f, tween(200)) }
                    if (shouldBlink) launch { blink(this@move) }
                }
            }
        }
    }
}

private suspend fun blink(motion: FigureMotionState) {
    motion.eyes.withLock {
        try {
            motion.open.animateTo(0.08f, tween(durationMillis = 100, easing = LinearEasing))
            motion.open.animateTo(1f, tween(durationMillis = 160, easing = LinearEasing))
        } finally {
            if (motion.open.value != 1f) withContext(NonCancellable) {
                motion.open.snapTo(1f)
            }
        }
    }
}

private suspend fun blinkLoop(motion: FigureMotionState) {
    delay(5_000L)
    while (true) {
        blink(motion)
        if (Random.nextInt(5) == 0) {
            delay(120)
            blink(motion)
        }
        delay(Random.nextLong(4_000L, 9_001L))
    }
}

private suspend fun standUp(motion: FigureMotionState) {
    motion.pose.animateTo(0f, figureSpring())
    motion.pose.animateTo(-0.12f, tween(durationMillis = 110, easing = EaseOut))
    coroutineScope {
        launch { motion.pose.animateTo(1f, figureSpring()) }
        launch {
            delay(740L)
            blink(motion)
        }
    }
}

private suspend fun answer(motion: FigureMotionState, tap: FigureTap, restLook: () -> Float) {
    when (tap) {
        FigureTap.Figure -> coroutineScope {
            // This tap can have cancelled the look to a tab, which would have turned the eyes back.
            if (motion.look.value != restLook()) launch { motion.look.animateTo(restLook(), tween(durationMillis = 120)) }
            motion.press.animateTo(1f, tween(durationMillis = 90, easing = EaseOut))
            motion.press.animateTo(0f, tween(durationMillis = 200))
            blink(motion)
        }
        is FigureTap.Tab -> {
            if (motion.press.value != 0f) motion.press.animateTo(0f, tween(durationMillis = 100))
            motion.look.animateTo(tap.look, tween(durationMillis = 120))
            blink(motion)
            delay(500)
            motion.look.animateTo(restLook(), tween(durationMillis = 200))
        }
    }
}

internal fun Modifier.figureTaps(motion: FigureMotionState) = pointerInput(motion) {
    detectTapGestures(onTap = { motion.taps.trySend(FigureTap.Figure) })
}

@Composable
internal fun CoderFigure(
    motion: FigureMotionState,
    modifier: Modifier = Modifier,
    takesTaps: Boolean = true,
) {
    val colors = CoderTheme.colors
    Canvas(
        modifier = modifier
            .clearAndSetSemantics {}
            .then(if (takesTaps) Modifier.figureTaps(motion) else Modifier)
            .drawWithCache {
                val density = density
                val dark = colors == CoderDarkPalette
                val sidePath = Path()
                val frontPath = Path()
                val leftEyePath = Path()
                val rightEyePath = Path()
                val sideFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = (if (dark) Color(0xFF171717) else Color(0xFF3F3F46)).toArgb()
                    style = Paint.Style.FILL
                }
                val frontFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = Color.Black.toArgb()
                    style = Paint.Style.FILL
                }
                val outline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = colors.contentPrimary.toArgb()
                    style = Paint.Style.STROKE
                    strokeWidth = 1.29f * density
                    strokeCap = Paint.Cap.ROUND
                    strokeJoin = Paint.Join.ROUND
                }
                val eyePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
                val glowColor = if (dark) Color.White else Color.Black
                val nearGlow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = glowColor.toArgb()
                    maskFilter = BlurMaskFilter(blurRadius(5.dp.toPx()), BlurMaskFilter.Blur.NORMAL)
                }
                val farGlow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = glowColor.toArgb()
                    maskFilter = BlurMaskFilter(blurRadius(25.dp.toPx()), BlurMaskFilter.Blur.NORMAL)
                }
                onDrawBehind {
                    val pose = motion.pose.value
                    val press = motion.press.value
                    val look = motion.look.value
                    val rise = motion.rise.value
                    val open = motion.open.value
                    sidePath.setShape(sideShape, pose, press, rise, density)
                    frontPath.setShape(frontShape, pose, press, rise, density)
                    leftEyePath.setEyeShape(leftEyeShape, pose, press, look, rise, density, open)
                    rightEyePath.setEyeShape(rightEyeShape, pose, press, look, rise, density, open)

                    val fillAlpha = clamp((pose - 0.02f) / 0.22f)
                    val outlineAlpha = 1f - clamp((pose - 0.2f) / 0.5f)
                    val eyeMix = clamp((pose - 0.1f) / 0.5f)
                    val glow = clamp((pose - 0.55f) / 0.45f)
                    sideFill.alpha = alpha(fillAlpha)
                    frontFill.alpha = alpha(fillAlpha)
                    outline.alpha = alpha(outlineAlpha)
                    eyePaint.color = mix(colors.contentPrimary, Color.White, eyeMix).toArgb()
                    eyePaint.alpha = 255
                    nearGlow.alpha = alpha(glow * if (dark) 0.20f else 0.10f)
                    farGlow.alpha = alpha(glow * if (dark) 0.25f else 0.12f)

                    val canvas = drawContext.canvas.nativeCanvas
                    if (glow > 0f) {
                        canvas.withTranslation(-3f * density, 0f) {
                            drawPath(sidePath, nearGlow)
                            drawPath(frontPath, nearGlow)
                        }
                        canvas.withTranslation(-14f * density, -10f * density) {
                            drawPath(sidePath, farGlow)
                            drawPath(frontPath, farGlow)
                        }
                    }
                    canvas.drawPath(sidePath, sideFill)
                    canvas.drawPath(frontPath, frontFill)
                    canvas.drawPath(sidePath, outline)
                    canvas.drawPath(frontPath, outline)
                    canvas.drawPath(leftEyePath, eyePaint)
                    canvas.drawPath(rightEyePath, eyePaint)
                }
            },
    ) {}
}

private fun blurRadius(sigmaPixels: Float) = (sigmaPixels - 0.5f) / 0.57735f

private fun alpha(value: Float) = (clamp(value) * 255f).roundToInt()

private fun clamp(value: Float) = value.coerceIn(0f, 1f)

private fun lerp(start: Float, stop: Float, fraction: Float) = start + (stop - start) * fraction

private fun lerp(start: Offset, stop: Offset, fraction: Float) =
    Offset(lerp(start.x, stop.x, fraction), lerp(start.y, stop.y, fraction))

private fun mix(start: Color, stop: Color, fraction: Float): Color {
    val amount = clamp(fraction)
    return Color(
        red = lerp(start.red, stop.red, amount),
        green = lerp(start.green, stop.green, amount),
        blue = lerp(start.blue, stop.blue, amount),
        alpha = lerp(start.alpha, stop.alpha, amount),
    )
}

private fun FigureShape.points(pose: Float, press: Float, rise: Float, density: Float): List<Offset> =
    corners.mapIndexed { index, corner ->
        val x = lerp(corner.a.x * 0.10762f + 56.85f, corner.b.x * 0.1f + 17f, pose)
        val y = lerp(corner.a.y * 0.10762f + 14f, corner.b.y * 0.1f + 17.05f, pose) +
            7f * press * clamp(pose / 0.6f) - if (index < 2) 8f * rise else 0f
        Offset(x * density, y * density)
    }

private fun FigureShape.eyePoints(
    pose: Float,
    press: Float,
    look: Float,
    rise: Float,
    density: Float,
): List<Offset> {
    val dx = 3.5f * look
    val dy = -0.134f * dx
    return points(pose, press, 0f, density).map { point ->
        Offset(point.x + dx * density, point.y + (dy - 8f * rise) * density)
    }
}

private fun Path.setShape(
    shape: FigureShape,
    pose: Float,
    press: Float,
    rise: Float,
    density: Float,
) {
    val points = shape.points(pose, press, rise, density)
    reset()
    moveTo(points[0].x, points[0].y)
    for (index in 1 until points.size) lineTo(points[index].x, points[index].y)
    close()
}

private fun Path.setEyeShape(
    shape: FigureShape,
    pose: Float,
    press: Float,
    look: Float,
    rise: Float,
    density: Float,
    open: Float,
) {
    val points = shape.eyePoints(pose, press, look, rise, density).toMutableList()
    val amount = (1f - open) / 2f
    val topLeft = points[0]
    val topRight = points[1]
    val bottomRight = points[2]
    val bottomLeft = points[3]
    points[0] = lerp(topLeft, bottomLeft, amount)
    points[1] = lerp(topRight, bottomRight, amount)
    points[2] = lerp(bottomRight, topRight, amount)
    points[3] = lerp(bottomLeft, topLeft, amount)
    reset()
    moveTo(points[0].x, points[0].y)
    for (index in 1 until points.size) lineTo(points[index].x, points[index].y)
    close()
}
