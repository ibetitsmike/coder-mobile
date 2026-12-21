package com.coder.agents.ui

import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SmoothTextTest {
    @Test fun `adaptive budget matches the pinned web schedule through a stall and shrink`() {
        // SmoothTextGoldens/schedule.json, seed 0. The first frame establishes the clock.
        val reveal = SmoothText()
        reveal.update(349, true)
        assertEquals(229, reveal.visible)
        fun frame(length: Int, millis: Double, expected: Int) {
            reveal.tick(length, millis)
            assertEquals(expected, reveal.visible)
        }
        frame(349, 4.171875, 230)
        frame(349, 6.9375, 232)
        frame(349, 4.171875, 233)
        reveal.update(351, true)
        frame(351, 33.375, 243)
        frame(351, 16.6875, 248)
        frame(351, 250.0, 275)
        reveal.update(333, true)
        frame(333, 16.6875, 278)
        reveal.update(4, true)
        assertEquals(4, reveal.visible)
        reveal.update(100, false)
        assertEquals(100, reveal.visible)
    }

    @Test fun `sub-character budgets accumulate on fast displays without banking idle time`() {
        val reveal = SmoothText()
        reveal.tick(0, 20_000.0)
        reveal.update(5, true)
        repeat(3) { reveal.tick(5, 4.0) }
        assertEquals(0, reveal.visible)
        reveal.tick(5, 4.0)
        assertEquals(1, reveal.visible)
        reveal.tick(5, 100.0)
        assertEquals(5, reveal.visible)
    }

    @Test fun `one burst drains over frames and new arrivals extend the same reveal without splitting graphemes`() = runTest {
        val clock = BroadcastFrameClock()
        val first = "👨‍👩‍👧‍👦"
        val source = mutableStateOf(first + " and ")
        val painted = mutableListOf<String>()
        val job = backgroundScope.launch(clock) {
            renderLiveText(source, SmoothText(), true) { painted.add(it) }
        }
        runCurrent()
        assertTrue(painted.isEmpty())
        fun frame(index: Int) {
            clock.sendFrame(index * 16_000_000L)
            runCurrent()
        }
        for (i in 0..8) frame(i)
        assertEquals(first, painted.first())
        source.value += "e\u0301 followed by more text."
        Snapshot.sendApplyNotifications()
        for (i in 9..50) frame(i)
        assertTrue(painted.size > 10)
        assertTrue(painted.all { source.value.startsWith(it) && !it.endsWith(" e") })
        assertTrue(painted.zipWithNext().all { (a, b) -> b.length > a.length })
        assertEquals(source.value, painted.last())
        assertFalse(clock.hasAwaiters)
        source.value = "new"
        Snapshot.sendApplyNotifications()
        runCurrent()
        assertEquals("new", painted.last())
        source.value += " cancelled"
        Snapshot.sendApplyNotifications()
        runCurrent()
        job.cancel()
        frame(51)
        assertEquals("new", painted.last())
    }

    @Test fun `bypass displays updates without a frame or replaying superseded chunks`() = runTest {
        val source = mutableStateOf("initial")
        val painted = mutableListOf<String>()
        backgroundScope.launch { renderLiveText(source, SmoothText(), false) { painted.add(it) } }
        runCurrent()
        source.value = "second"
        source.value = "latest"
        Snapshot.sendApplyNotifications()
        runCurrent()
        assertEquals(listOf("initial", "latest"), painted)
    }
}
