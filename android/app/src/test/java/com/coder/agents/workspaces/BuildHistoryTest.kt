package com.coder.agents.workspaces

import com.coder.agents.auth.SessionExpired
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class BuildHistoryTest {
    private fun entry(id: Int) = HistoricalBuild(WorkspaceBuild("b$id", BuildStatus.Running, "start", null, BuildStatus.Succeeded),
        "user", "cli", "https://coder.example.com/@team/dev/builds/$id".toHttpUrl())

    @Test fun `retry retains rows and offset counts full server pages across a shifted boundary`() = runBlocking {
        val offsets = mutableListOf<Int>()
        val problem = IOException()
        val history = BuildHistory { offset ->
            offsets.add(offset)
            when (offsets.size) {
                1 -> (1..25).map(::entry)
                2 -> throw problem
                3 -> (25..49).map(::entry)
                else -> listOf(entry(50))
            }
        }
        history.load()
        history.load()
        assertSame(problem, history.failure)
        assertEquals(25, history.entries.size)
        assertTrue(history.hasMore)
        repeat(3) { history.load() }
        assertEquals(listOf(0, 25, 25, 50), offsets)
        assertEquals((1..50).map(::entry), history.entries)
        assertFalse(history.hasMore)
        assertNull(history.failure)
    }

    @Test fun `a fully duplicated shifted page keeps paging to the older rows`() = runBlocking {
        val offsets = mutableListOf<Int>()
        val history = BuildHistory { offset ->
            offsets.add(offset)
            if (offset < 50) (1..25).map(::entry) else (26..30).map(::entry)
        }
        history.load()
        history.load()
        assertTrue(history.hasMore)
        assertEquals((1..25).map(::entry), history.entries)
        assertEquals(listOf(0, 25), offsets)
        history.load()
        assertEquals((1..30).map(::entry), history.entries)
        assertFalse(history.hasMore)
        history.load()
        assertEquals(listOf(0, 25, 50), offsets)
    }

    @Test fun `overlapping taps share one page and cancellation releases the same offset`() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val offsets = mutableListOf<Int>()
        val history = BuildHistory { offset ->
            offsets.add(offset)
            if (started.complete(Unit)) CompletableDeferred<Unit>().await()
            emptyList()
        }
        val loading = launch { history.load() }
        started.await()
        history.load()
        assertTrue(history.loading)
        loading.cancelAndJoin()
        assertFalse(history.loading)
        assertNull(history.failure)
        history.load()
        assertFalse(history.hasMore)
        assertEquals(listOf(0, 0), offsets)
    }

    @Test fun `expired session is not presented as a retryable page failure`() {
        val history = BuildHistory { throw SessionExpired() }
        assertThrows(SessionExpired::class.java) { runBlocking { history.load() } }
        assertFalse(history.loading)
        assertNull(history.failure)
    }
}
