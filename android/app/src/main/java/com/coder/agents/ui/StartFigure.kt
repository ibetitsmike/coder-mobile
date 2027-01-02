package com.coder.agents.ui

import kotlin.math.cos
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** The figure of the start page in a view of 412 x 915, a port of the product owner's demo (DECISIONS P131). */
internal object StartFigure {
    const val width = 412f
    const val edges = 20
    /** x1, y1, x2, y2, and the opacity at each end. */
    const val edgeSize = 6

    private val body = doubleArrayOf(42.24, 43.39, 366.07, 0.0, 461.7, 713.83, 137.88, 757.22)
    private val eyes = arrayOf(
        doubleArrayOf(170.4, 90.71, 219.68, 84.11, 232.89, 182.66, 183.61, 189.27),
        doubleArrayOf(261.92, 78.45, 311.2, 71.85, 324.4, 170.4, 275.12, 177.0),
    )
    private const val bodyHeight = 720.21
    private const val depth = 37.24
    private const val front = 0.38
    private const val back = 0.12

    /**
     * [pull] goes from 0 to 1 and pulls the camera back, [swing] is the slow movement at rest between -1 and 1,
     * and [open] is 1 for open eyes.
     */
    fun edges(pull: Double, swing: Double, open: Double): FloatArray {
        val camera = Camera(pull, swing)
        val near = Array(4) { camera.project(body[2 * it], body[2 * it + 1], 0.0) }
        val far = Array(4) { camera.project(body[2 * it], body[2 * it + 1], depth) }
        val nearShows = area(*near) > 0
        val farShows = area(*far) < 0
        val sideShows = BooleanArray(4) { area(near[(it + 1) % 4], near[it], far[it], far[(it + 1) % 4]) > 0 }
        val lines = FloatArray(edges * edgeSize)
        var at = 0
        fun line(from: DoubleArray, to: DoubleArray, opacity: Double) {
            lines[at++] = from[0].toFloat()
            lines[at++] = from[1].toFloat()
            lines[at++] = to[0].toFloat()
            lines[at++] = to[1].toFloat()
            lines[at++] = (from[2] * opacity).toFloat()
            lines[at++] = (to[2] * opacity).toFloat()
        }
        for (side in 0 until 4) {
            val next = (side + 1) % 4
            line(near[side], near[next], if (nearShows || sideShows[side]) front else back)
            line(far[side], far[next], if (farShows || sideShows[side]) front else back)
            line(near[side], far[side], if (sideShows[side] || sideShows[(side + 3) % 4]) front else back)
        }
        for (eye in eyes) {
            val corners = Array(4) {
                val x = eye[2 * it]
                val y = eye[2 * it + 1]
                val acrossX = eye[2 * (3 - it)]
                val acrossY = eye[2 * (3 - it) + 1]
                camera.project((x + acrossX) / 2 + (x - acrossX) / 2 * open, (y + acrossY) / 2 + (y - acrossY) / 2 * open, 0.0)
            }
            for (side in 0 until 4) line(corners[side], corners[(side + 1) % 4], if (nearShows) front else 0.0)
        }
        return lines
    }

    private fun area(vararg points: DoubleArray): Double {
        var sum = 0.0
        points.forEachIndexed { index, point ->
            val next = points[(index + 1) % points.size]
            sum += point[0] * next[1] - point[1] * next[0]
        }
        return sum
    }

    private class Camera(pull: Double, swing: Double) {
        private val left = 1 - pull * pull * (3 - 2 * pull)
        private val away = distance * nearest.pow(1 - pull)
        private val closeness = (distance / away - 1) / (1 / nearest - 1)
        private val yaw = -0.8 * left
        private val pitch = 0.95 * left
        private val lean = away / distance * (1 - left) * (1 + 0.1 * swing)
        private val leanX = (-1061 - body[0]) * lean
        private val leanY = (750 - body[1]) * lean
        private val originX = 54 + (190 - 54) * closeness
        private val originY = 173 + (308 - 173) * closeness

        /** The place in the view and the opacity there. */
        fun project(x: Double, y: Double, z: Double): DoubleArray {
            val fromX = x - body[0]
            val fromY = y - body[1]
            val across = fromX * 0.99114 - fromY * 0.1328
            val down = fromX * 0.1328 + fromY * 0.99114
            val turnedAcross = across * cos(yaw) + z * sin(yaw)
            val turnedZ = z * cos(yaw) - across * sin(yaw)
            val turnedDown = down * cos(pitch) - turnedZ * sin(pitch)
            val size = distance / (away + down * sin(pitch) + turnedZ * cos(pitch))
            val shift = distance / away - distance / (away + z)
            return doubleArrayOf(
                originX + scale * ((turnedAcross * 0.99114 + turnedDown * 0.1328) * size + leanX * shift),
                originY + scale * ((turnedDown * 0.99114 - turnedAcross * 0.1328) * size + leanY * shift),
                size * away / distance * min(1.0, 1.3 * (1 - down / bodyHeight)),
            )
        }

        private companion object {
            const val distance = 1000.0
            const val nearest = 0.02
            const val scale = 0.76
        }
    }
}
