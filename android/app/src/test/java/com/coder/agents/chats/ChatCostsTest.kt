package com.coder.agents.chats

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import java.time.Instant
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChatCostsTest {
    private fun chat(id: String, status: String = "waiting") =
        ChatSummary(id, "t", status, Instant.now())

    @Test fun `a failed cost request leaves nothing instead of a fake zero`() = runBlocking {
        var failing = true
        val costs = ChatCosts({ if (failing) throw IOException("down") else ChatCost(5_000) })
        val entry = costs.entry("r")
        entry.load()
        assertNull(entry.cost)
        failing = false
        entry.turnEnded()
        entry.load()
        assertEquals(ChatCost(5_000), entry.cost)
    }

    @Test fun `a fresh cost is not fetched again until its turn ends`() = runBlocking {
        val calls = AtomicInteger()
        val costs = ChatCosts({ calls.incrementAndGet(); ChatCost(1_284_000) })
        val entry = costs.entry("r")
        entry.load()
        entry.load()
        assertEquals(1, calls.get())
        entry.turnEnded()
        entry.load()
        assertEquals(2, calls.get())
    }

    @Test fun `loads cap the parallel requests`() = runBlocking {
        val gate = AtomicInteger()
        val peak = AtomicInteger()
        val costs = ChatCosts({
            val now = gate.incrementAndGet()
            peak.accumulateAndGet(now, ::maxOf)
            delay(20)
            gate.decrementAndGet()
            ChatCost(1)
        })
        val entries = (1..12).map { costs.entry("r$it") }
        entries.map { async { it.load() } }.awaitAll()
        assertEquals(4, peak.get())
    }

    @Test fun `a turn end reports the root once and again only after it works`() {
        val costs = ChatCosts({ ChatCost() })
        costs.turnEnds(listOf(chat("r", status = "running")))
        assertEquals(emptyList<String>(), costs.turnEnds(listOf(chat("r", status = "running"))))
        assertEquals(listOf("r"), costs.turnEnds(listOf(chat("r", status = "waiting"))))
        assertEquals(emptyList<String>(), costs.turnEnds(listOf(chat("r", status = "waiting"))))
        costs.turnEnds(listOf(chat("r", status = "interrupting")))
        assertEquals(listOf("r"), costs.turnEnds(listOf(chat("r"))))
    }

    @Test fun `the turn end of a subagent counts for its root`() {
        val costs = ChatCosts({ ChatCost() })
        val root = ChatSummary("r", "t", "waiting", Instant.now(), children = listOf(chat("c1")))
        costs.turnEnds(listOf(ChatSummary("r", "t", "running", Instant.now(), children = listOf(chat("c1")))))
        assertEquals(listOf("r"), costs.turnEnds(listOf(root)))
    }

    @Test fun `a root that leaves the rows forgets its working state`() {
        val costs = ChatCosts({ ChatCost() })
        costs.turnEnds(listOf(chat("r", status = "running")))
        costs.turnEnds(emptyList())
        assertEquals(emptyList<String>(), costs.turnEnds(listOf(chat("r"))))
    }
}
