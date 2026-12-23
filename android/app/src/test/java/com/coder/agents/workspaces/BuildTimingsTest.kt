package com.coder.agents.workspaces

import java.io.IOException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class BuildTimingsTest {
    private fun timeline(reported: Int, drawable: Boolean = true) = BuildTimeline(emptyList(), null, drawable, reported)

    @Test fun `reads each second until every startup script reported`() = runTest {
        var reads = 0
        val timings = BuildTimings { timeline(reads++) }
        timings.load(scripts = 2)
        assertEquals(3, reads)
        assertEquals(2_000, currentTime)
        assertEquals(2, timings.timeline?.reported)
        timings.load(scripts = 2)
        assertEquals(3, reads)
    }

    @Test fun `stops after a minute of missing scripts`() = runTest {
        var reads = 0
        val timings = BuildTimings { reads++; timeline(0, drawable = false) }
        val load = launch { timings.load(scripts = 1) }
        runCurrent()
        assertFalse(timings.empty)
        load.join()
        assertEquals(maxTimingReads, reads)
        assertTrue(timings.empty)
    }

    @Test fun `a build without startup scripts reads once`() = runTest {
        var reads = 0
        val timings = BuildTimings { reads++; timeline(0) }
        timings.load(scripts = 0)
        assertEquals(1, reads)
        assertFalse(timings.empty)
    }

    @Test fun `a failed first read can be retried and a failed later read keeps the timeline`() = runTest {
        var reads = 0
        val timings = BuildTimings {
            reads++
            if (reads == 2) timeline(0) else throw IOException()
        }
        timings.load(scripts = 1)
        assertTrue(timings.failed)
        assertFalse(timings.empty)
        timings.load(scripts = 1)
        assertFalse(timings.failed)
        assertNotNull(timings.timeline)
        assertEquals(3, reads)
        timings.load(scripts = 1)
        assertEquals(3, reads)
    }

    @Test fun `a screen that left before the reads ended reads again when it returns`() = runTest {
        var reads = 0
        val timings = BuildTimings { reads++; timeline(if (reads < 3) 0 else 1) }
        val load = launch { timings.load(scripts = 1) }
        runCurrent()
        load.cancelAndJoin()
        assertEquals(1, reads)
        timings.load(scripts = 1)
        assertEquals(3, reads)
    }
}
