package com.coder.agents.chats

import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChatCostsTest {
    private val first = Instant.EPOCH
    private val later = first.plusSeconds(60)

    @Test fun `a failed request shows nothing at first and later keeps the last cost`() = runBlocking {
        var failing = true
        val entry = ChatCosts({ if (failing) throw IOException("down") else ChatCost(5_000) }).entry("r")
        entry.load(first)
        assertNull(entry.cost)
        failing = false
        entry.load(first)
        assertEquals(ChatCost(5_000), entry.cost)
        failing = true
        entry.load(later)
        assertEquals(ChatCost(5_000), entry.cost)
    }

    @Test fun `a cost is fetched again when the chat changed or the cost is old`() = runBlocking {
        var calls = 0L
        var clock = 0L
        val entry = ChatCosts({ ChatCost(++calls) }, now = { clock }).entry("r")
        entry.load(first)
        entry.load(first)
        assertEquals(1, calls)
        // The next turn runs: the cost waits until it ends.
        entry.load(null)
        assertEquals(1, calls)
        entry.load(later)
        assertEquals(ChatCost(2), entry.cost)
        clock += 29_999
        entry.load(later)
        assertEquals(2, calls)
        clock++
        entry.load(later)
        assertEquals(ChatCost(3), entry.cost)
    }

    @Test fun `loads cap the parallel requests`() = runBlocking {
        var running = 0
        var peak = 0
        val costs = ChatCosts({
            peak = maxOf(peak, ++running)
            delay(20)
            running--
            ChatCost(1)
        })
        (1..12).map { async { costs.entry("r$it").load(first) } }.awaitAll()
        assertEquals(4, peak)
    }
}
