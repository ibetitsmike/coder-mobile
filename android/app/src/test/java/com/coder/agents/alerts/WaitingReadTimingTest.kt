package com.coder.agents.alerts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WaitingReadTimingTest {
    private var now = 0L
    private val timing = WaitingReadTiming { now }

    private fun update(
        chat: String = "chat",
        waiting: Boolean = true,
        live: Boolean = true,
        running: Boolean = true,
        changed: Boolean = false,
    ) = timing.update(chat, waiting, live, running, changed)

    private fun initial(chat: String = "chat") {
        now = 0L
        assertEquals(WaitingReadAction.Now, update(chat, changed = true).action)
        timing.readStarted(chat)
    }

    @Test fun `true after false reads now`() {
        initial()
        now = 1_000L
        assertEquals(WaitingReadAction.Nothing, update(waiting = false).action)
        now = 2_000L
        assertEquals(WaitingReadAction.Now, update().action)
    }

    @Test fun `true again after five seconds is planned for second thirty`() {
        initial()
        now = 5_000L
        assertEquals(
            WaitingReadDecision(WaitingReadAction.Later, 30_000L),
            update(),
        )
    }

    @Test fun `events inside the window share one planned read`() {
        initial()
        val decisions = listOf(5, 10, 20).map { second ->
            now = second * 1_000L
            update()
        }
        assertEquals(List(3) {
            WaitingReadDecision(WaitingReadAction.Later, 30_000L)
        }, decisions)
        now = 30_000L
        timing.readStarted("chat")
        now = 31_000L
        assertEquals(
            WaitingReadDecision(WaitingReadAction.Later, 60_000L),
            update(),
        )
    }

    @Test fun `true again after forty seconds reads now`() {
        initial()
        now = 40_000L
        assertEquals(WaitingReadAction.Now, update().action)
    }

    @Test fun `false drops the plan`() {
        initial()
        now = 5_000L
        val planned = update()
        val plannedAt = requireNotNull(planned.at)
        assertTrue(timing.isPlanned("chat", plannedAt))
        now = 6_000L
        assertEquals(WaitingReadAction.Nothing, update(waiting = false).action)
        assertFalse(timing.isPlanned("chat", plannedAt))
    }

    @Test fun `a row of the list never plans`() {
        initial()
        now = 5_000L
        assertEquals(WaitingReadAction.Nothing, update(live = false).action)
        assertFalse(timing.isPlanned("chat", 30_000L))
    }

    @Test fun `two chats do not disturb each other`() {
        initial("one")
        now = 10_000L
        assertEquals(WaitingReadAction.Now, update("two", changed = true).action)
        timing.readStarted("two")
        now = 15_000L
        assertEquals(30_000L, update("one").at)
        now = 20_000L
        assertEquals(40_000L, update("two").at)
    }

    @Test fun `a planned read at its exact time is wanted`() {
        initial()
        now = 5_000L
        val plannedAt = requireNotNull(update().at)
        now = plannedAt
        assertTrue(timing.isPlanned("chat", plannedAt))
        timing.readStarted("chat")
        assertEquals(
            WaitingReadDecision(WaitingReadAction.Later, plannedAt + 30_000L),
            update(),
        )
    }
}
