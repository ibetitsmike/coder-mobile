package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StartAnimationTest {
    private val indexes = listOf(0f, 1f, 1.5f, 2f, 3f, 3.5f, 4f, 5f, 6f)

    private fun animation(plays: Boolean = true) = StartAnimation(plays) { 4.0 }

    private fun StartAnimation.play(seconds: Double) = repeat((seconds * 100).toInt()) { advance(0.01) }

    private fun StartAnimation.assertContent(shown: Float) = indexes.forEach { assertEquals("index $it", shown, shown(it), 0.001f) }

    @Test fun `it fades in, pulls back, brings the content and rests`() {
        val start = animation()
        assertEquals(StartAnimation.Pose(pull = 0.0, opacity = 0f), start.pose)
        start.play(0.9)
        assertEquals(1f, start.pose.opacity, 0.001f)
        while (start.pose.pull <= 0.96) {
            start.assertContent(0f)
            start.advance(0.01)
        }
        start.play(0.3)
        assertFalse(start.resting)
        assertTrue(start.shown(0f) > start.shown(1f) && start.shown(1f) > start.shown(2f) && start.shown(2f) > 0f)
        assertEquals(0f, start.shown(6f), 0f)
        start.play(2.0)
        assertTrue(start.resting)
        assertEquals(1.0, start.pose.pull, 0.0)
        start.assertContent(1f)
    }

    @Test fun `it blinks and swings at rest`() {
        val start = animation(plays = false)
        assertEquals(StartAnimation.Pose(), start.pose)
        start.assertContent(1f)
        for (wait in listOf(1.5, 3.76)) {
            start.advance(wait)
            assertEquals(1.0, start.pose.open, 0.001)
            start.advance(0.12)
            assertEquals(0.06, start.pose.open, 0.001)
            start.advance(0.12)
            assertEquals(1.0, start.pose.open, 0.001)
        }
        assertEquals(1.0, StartAnimation.swing(5.0), 0.001)
        assertEquals(0.0, StartAnimation.swing(10.0), 0.001)
        assertEquals(-1.0, StartAnimation.swing(15.0), 0.001)
        assertEquals(1.0, StartAnimation.swing(25.0), 0.001)
    }

    @Test fun `it draws few frames at rest and all of them for a blink`() {
        val start = animation(plays = false)
        assertEquals(70, start.pauseMillis())
        start.advance(1.46)
        assertTrue(start.pauseMillis() in 39L..40L)
        start.advance(0.05)
        assertEquals(0, start.pauseMillis())
        start.advance(0.3)
        assertEquals(70, start.pauseMillis())
        assertEquals(0, animation().pauseMillis())
    }

    @Test fun `a tap ends it and the content still rises`() {
        val start = animation()
        start.play(2.0)
        start.skipOrReplay()
        assertTrue(start.resting)
        assertEquals(StartAnimation.Pose(), start.pose)
        start.assertContent(0f)
        start.play(1.7)
        start.assertContent(1f)
    }

    @Test fun `a tap between the content and the end ends it`() {
        val start = animation()
        start.play(5.0)
        assertTrue(!start.resting && start.shown(0f) > 0f)
        start.skipOrReplay()
        assertTrue(start.resting)
    }

    @Test fun `a tap at rest sends the content away and plays again`() {
        val start = animation(plays = false)
        start.skipOrReplay()
        assertFalse(start.resting)
        assertEquals(0.0, start.pose.pull, 0.0)
        start.assertContent(1f)
        start.play(0.15)
        assertTrue(start.shown(3f) in 0.1f..0.9f)
        start.play(0.15)
        start.assertContent(0f)
        start.play(7.0)
        assertTrue(start.resting)
        start.assertContent(1f)
    }

    @Test fun `a tap while the content leaves brings it back`() {
        val start = animation(plays = false)
        start.skipOrReplay()
        start.play(0.1)
        start.skipOrReplay()
        assertTrue(start.resting)
        start.assertContent(1f)
    }

    @Test fun `a link or a later page shows the final picture at once`() {
        for (seconds in listOf(0.0, 2.0, 5.0)) {
            val start = animation()
            start.play(seconds)
            start.end()
            assertTrue(start.resting)
            assertEquals(StartAnimation.Pose(), start.pose)
            start.assertContent(1f)
        }
    }
}
