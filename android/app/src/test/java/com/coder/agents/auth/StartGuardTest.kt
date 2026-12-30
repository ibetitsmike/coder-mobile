package com.coder.agents.auth

import com.coder.agents.news.FakeSharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StartGuardTest {
    @Test fun `a crash a normal background end and another crash hold the next start`() {
        val starts = Starts()

        assertFalse(starts.start())
        starts.crash()
        starts.normalEnd()
        assertFalse(starts.start())
        starts.crash()
        assertTrue(starts.start())
    }

    @Test fun `a good start between crashes does not hold`() {
        val starts = Starts()

        assertFalse(starts.start())
        starts.crash()
        assertFalse(starts.start())
        starts.normalEnd()
        assertFalse(starts.start())
        starts.crash()
        assertFalse(starts.start())
    }

    @Test fun `a held start stays held through process ends without a choice`() {
        val starts = Starts()
        starts.reachHeld()
        val reads = starts.crashReads

        repeat(3) {
            starts.normalEnd()
            assertTrue(starts.start())
        }

        assertEquals(reads, starts.crashReads)
    }

    @Test fun `try again gives two new crashes before holding`() {
        val starts = Starts()
        starts.reachHeld()

        starts.guard.release()
        starts.guard.opening()
        starts.crash()
        assertFalse(starts.start())
        starts.crash()
        assertTrue(starts.start())
    }

    @Test fun `release lets another deployment or sign out start normally`() {
        val starts = Starts()
        starts.reachHeld()

        starts.guard.release()

        assertFalse(starts.start())
    }

    @Test fun `a crash after a start longer than thirty seconds does not hold`() {
        val starts = Starts()
        assertFalse(starts.start())
        starts.crash()
        assertFalse(starts.start())
        starts.crash(after = 31_000)

        assertFalse(starts.start())
    }

    private class Starts {
        val guard: StartGuard
        var now = 0L
        val crashes = mutableListOf<Long>()
        var crashReads = 0
            private set

        init {
            guard = StartGuard(
                FakeSharedPreferences(),
                {
                    crashReads++
                    crashes.toList()
                },
                { now },
            )
        }

        fun start(after: Long = 1_000L): Boolean {
            now += after
            val held = guard.holds()
            if (!held) guard.opening()
            return held
        }

        fun crash(after: Long = 1_000L) {
            now += after
            crashes += now
        }

        fun normalEnd(after: Long = 1_000L) {
            now += after
        }

        fun reachHeld() {
            assertFalse(start())
            crash()
            assertFalse(start())
            crash()
            assertTrue(start())
        }
    }
}
