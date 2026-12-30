package com.coder.agents.alerts

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WaitingReadTimingTest {
    private var now = Instant.EPOCH
    private val timing = WaitingReadTiming { now }

    private fun update(
        chat: String = "chat",
        waiting: Boolean = true,
        live: Boolean = true,
        running: Boolean = true,
        changed: Boolean = false,
    ) = timing.update(chat, waiting, live, running, changed)

    private fun initial(chat: String = "chat") {
        now = Instant.EPOCH
        assertEquals(WaitingReadAction.Now, update(chat, changed = true).action)
        assertTrue(timing.readStarted(chat))
    }

    @Test fun `true after false reads now`() {
        initial()
        now = Instant.EPOCH.plusSeconds(1)
        assertEquals(WaitingReadAction.Nothing, update(waiting = false).action)
        now = Instant.EPOCH.plusSeconds(2)
        assertEquals(WaitingReadAction.Now, update().action)
    }

    @Test fun `true again after five seconds is planned for second thirty`() {
        initial()
        now = Instant.EPOCH.plusSeconds(5)
        assertEquals(
            WaitingReadDecision(WaitingReadAction.Later, Instant.EPOCH.plusSeconds(30)),
            update(),
        )
    }

    @Test fun `events inside the window share one planned read`() {
        initial()
        val decisions = listOf(5, 10, 20).map { second ->
            now = Instant.EPOCH.plusSeconds(second.toLong())
            update()
        }
        assertEquals(List(3) {
            WaitingReadDecision(WaitingReadAction.Later, Instant.EPOCH.plusSeconds(30))
        }, decisions)
        now = Instant.EPOCH.plusSeconds(30)
        assertTrue(timing.readStarted("chat"))
        now = Instant.EPOCH.plusSeconds(31)
        assertEquals(
            WaitingReadDecision(WaitingReadAction.Later, Instant.EPOCH.plusSeconds(60)),
            update(),
        )
    }

    @Test fun `true again after forty seconds reads now`() {
        initial()
        now = Instant.EPOCH.plusSeconds(40)
        assertEquals(WaitingReadAction.Now, update().action)
    }

    @Test fun `false drops the plan`() {
        initial()
        now = Instant.EPOCH.plusSeconds(5)
        val planned = update()
        val plannedAt = requireNotNull(planned.at)
        assertTrue(timing.isPlanned("chat", plannedAt))
        now = Instant.EPOCH.plusSeconds(6)
        assertEquals(WaitingReadAction.Nothing, update(waiting = false).action)
        assertFalse(timing.isPlanned("chat", plannedAt))
    }

    @Test fun `a row of the list never plans`() {
        initial()
        now = Instant.EPOCH.plusSeconds(5)
        assertEquals(WaitingReadAction.Nothing, update(live = false).action)
        assertFalse(timing.isPlanned("chat", Instant.EPOCH.plusSeconds(30)))
    }

    @Test fun `two chats do not disturb each other`() {
        initial("one")
        now = Instant.EPOCH.plusSeconds(10)
        assertEquals(WaitingReadAction.Now, update("two", changed = true).action)
        assertTrue(timing.readStarted("two"))
        now = Instant.EPOCH.plusSeconds(15)
        assertEquals(Instant.EPOCH.plusSeconds(30), update("one").at)
        now = Instant.EPOCH.plusSeconds(20)
        assertEquals(Instant.EPOCH.plusSeconds(40), update("two").at)
    }
}
