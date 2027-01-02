package com.coder.agents.ui

import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class CoderFigureTest {
    @Test fun `a tab tap releases a figure press`() = runTest {
        val motion = FigureMotionState(0f)
        val move = startMove(motion) { false }
        runCurrent()
        motion.taps.trySend(FigureTap.Figure)
        runCurrent()
        advanceTimeBy(45)
        runCurrent()
        motion.taps.trySend(FigureTap.Tab(0.4f))
        runCurrent()
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(0f, motion.press.value, 0.01f)
        move.cancel()
    }

    @Test fun `a figure tap restores the resting look after a tab tap`() = runTest {
        val motion = FigureMotionState(0f)
        val move = startMove(motion) { false }
        runCurrent()
        motion.taps.trySend(FigureTap.Tab(1f))
        runCurrent()
        advanceTimeBy(300)
        runCurrent()
        motion.taps.trySend(FigureTap.Figure)
        runCurrent()
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(0f, motion.look.value, 0.01f)
        move.cancel()
    }

    @Test fun `a figure that only comes back keeps its final pose`() = runTest {
        val motion = FigureMotionState(1f)
        val move = backgroundScope.launch(frameClock()) { motion.move({ false }, stand = false) }
        repeat(20) {
            advanceTimeBy(50)
            runCurrent()
            assertEquals(1f, motion.pose.value, 0f)
        }
        move.cancel()
    }

    @Test fun `a figure tap restores the needed look after a tab tap`() = runTest {
        val motion = FigureMotionState(0f)
        val move = startMove(motion) { true }
        runCurrent()
        motion.taps.trySend(FigureTap.Tab(1f))
        runCurrent()
        advanceTimeBy(300)
        runCurrent()
        motion.taps.trySend(FigureTap.Figure)
        runCurrent()
        advanceTimeBy(1_000)
        runCurrent()
        assertEquals(lookAtChats, motion.look.value, 0.01f)
        move.cancel()
    }

    @Test fun `a cancelled blink leaves the eyes open`() = runTest {
        val needsYou = mutableStateOf(false)
        val motion = FigureMotionState(0f)
        val move = startMove(motion) { needsYou.value }
        runCurrent()
        needsYou.value = true
        Snapshot.sendApplyNotifications()
        runCurrent()
        advanceTimeBy(80)
        runCurrent()
        needsYou.value = false
        Snapshot.sendApplyNotifications()
        runCurrent()
        advanceTimeBy(300)
        runCurrent()
        assertEquals(1f, motion.open.value, 0.01f)
        move.cancel()
    }

    @Test fun `cancelling move during a blink leaves the eyes open`() = runTest {
        val needsYou = mutableStateOf(false)
        val motion = FigureMotionState(0f)
        val move = startMove(motion) { needsYou.value }
        runCurrent()
        needsYou.value = true
        Snapshot.sendApplyNotifications()
        runCurrent()
        advanceTimeBy(80)
        runCurrent()
        move.cancelAndJoin()
        assertEquals(1f, motion.open.value, 0.01f)
    }

    @Test fun `needs you during standing up finishes in the raised pose`() = runTest {
        val needsYou = mutableStateOf(false)
        val motion = FigureMotionState(0f)
        val move = startMove(motion) { needsYou.value }
        runCurrent()
        needsYou.value = true
        Snapshot.sendApplyNotifications()
        runCurrent()
        advanceTimeBy(2_000)
        runCurrent()
        assertEquals(1f, motion.pose.value, 0.01f)
        assertEquals(1f, motion.rise.value, 0.01f)
        move.cancel()
    }

    private fun TestScope.startMove(motion: FigureMotionState, needsYou: () -> Boolean) =
        backgroundScope.launch(frameClock()) {
            motion.move(needsYou)
        }

    private fun TestScope.frameClock() = object : MonotonicFrameClock {
        override suspend fun <R> withFrameNanos(onFrame: (Long) -> R): R {
            delay(16)
            return onFrame(testScheduler.currentTime * 1_000_000)
        }
    }
}
