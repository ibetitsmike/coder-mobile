package com.coder.agents.ui

import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.EaseIn
import androidx.compose.animation.core.EaseInOut
import androidx.compose.animation.core.EaseOut
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import kotlin.math.min
import kotlin.random.Random
import kotlinx.coroutines.delay

/**
 * The movement of the start page (DECISIONS P131). Every pose follows from the seconds that [advance] counts,
 * so a page that a rotation makes again goes on where it was. Without [plays] it shows the final picture.
 */
internal class StartAnimation(plays: Boolean, private val blinkGap: () -> Double = { Random.nextDouble(3.5, 6.5) }) {
    data class Pose(val pull: Double = 1.0, val swing: Double = 0.0, val open: Double = 1.0, val opacity: Float = 1f)

    /** Whether the figure only blinks and swings. */
    var resting by mutableStateOf(!plays)
        private set

    /** Since the start, or since the rest began. */
    private var time by mutableDoubleStateOf(0.0)

    /** Since the content began to come. Stands still when all of it is there, so the buttons cost nothing at rest. */
    private var rise by mutableDoubleStateOf(if (plays) 0.0 else riseEnd)
    private var leave by mutableDoubleStateOf(0.0)
    private var leaving = false
    private var blinkAt = firstBlink

    val pose: Pose
        get() = if (resting) Pose(swing = swing(time), open = open(time))
        else Pose(pull = pull(time), opacity = EaseOut.transform(min(1.0, time / fadeTime).toFloat()))

    /** How much of its way the content with [index] has come, 1 at its place. */
    fun shown(index: Float): Float {
        val come = riseCurve.transform((rise - riseStep * index).coerceIn(0.0, 1.0).toFloat())
        return come * (1 - EaseIn.transform((leave / leaveTime).toFloat()))
    }

    fun advance(seconds: Double) {
        time += seconds
        if (!resting && time >= pullTime) {
            time -= pullTime
            resting = true
        }
        if (resting && time > blinkAt + blinkTime) blinkAt += blinkGap()
        if (leaving) {
            leave = min(leave + seconds, leaveTime)
            if (leave == leaveTime) stopLeaving(0.0)
        } else if (resting || pull(time) > contentAtPull) rise = min(rise + seconds, riseEnd)
    }

    /** The content can be there before the figure is at its end. Until then a tap ends it. */
    fun skipOrReplay() {
        if (!resting) return rest()
        resting = false
        time = 0.0
        leaving = true
    }

    /** Shows the final picture at once. */
    fun end() {
        if (!resting) rest()
        stopLeaving(riseEnd)
    }

    private fun rest() {
        resting = true
        time = 0.0
        blinkAt = firstBlink
        if (leaving) stopLeaving(rise)
    }

    private fun stopLeaving(rise: Double) {
        leaving = false
        leave = 0.0
        this.rise = rise
    }

    /** Counts the frames until it is cancelled. */
    suspend fun run() {
        var last = withFrameNanos { it }
        while (true) {
            pauseMillis().let { if (it > 0) delay(it) }
            withFrameNanos { now ->
                // A slow start of the app does not skip a part of the animation.
                advance(min((now - last) / 1e9, longestStep))
                last = now
            }
        }
    }

    /** The swing is slow enough for few frames. They are what the page costs at rest. */
    internal fun pauseMillis(): Long =
        if (!resting || rise < riseEnd || time >= blinkAt) 0 else (min(restStep, blinkAt - time) * 1000).toLong()

    private fun open(rest: Double): Double {
        val half = (rest - blinkAt) / (blinkTime / 2)
        if (half <= 0 || half >= 2) return 1.0
        return 1 - 0.94 * EaseInOut.transform((if (half < 1) half else 2 - half).toFloat())
    }

    internal companion object {
        const val pullTime = 5.6
        const val firstBlink = 1.5
        const val blinkTime = 0.24
        const val leaveTime = 0.25
        private const val fadeTime = 0.9
        private const val contentAtPull = 0.96
        private const val firstSwing = 5.0
        private const val swingTime = 10.0
        private const val riseStep = 0.11
        private const val lastIndex = 6
        private const val riseEnd = 1 + riseStep * lastIndex
        private const val restStep = 0.07
        private const val longestStep = 0.2
        private val pullCurve = CubicBezierEasing(0.45f, 0f, 0.25f, 1f)
        private val riseCurve = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

        fun pull(time: Double) = pullCurve.transform((time / pullTime).coerceAtMost(1.0).toFloat()).toDouble()

        fun swing(rest: Double): Double {
            if (rest < firstSwing) return EaseInOut.transform((rest / firstSwing).toFloat()).toDouble()
            val turns = (rest - firstSwing) / swingTime
            val progress = EaseInOut.transform((turns % 1).toFloat()).toDouble()
            return if (turns.toInt() % 2 == 0) 1 - 2 * progress else 2 * progress - 1
        }
    }
}
