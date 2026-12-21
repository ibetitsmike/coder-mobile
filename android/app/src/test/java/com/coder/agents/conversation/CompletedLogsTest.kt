package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.workspaces.WorkspaceBuilds
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class CompletedLogsTest {
    private val origin = "https://coder.example.com/".toHttpUrl()

    @Test fun `parallel readers share a snapshot but different builds do not block each other`() = runBlocking {
        withTimeout(3000) {
            val count = AtomicInteger()
            val started = CompletableDeferred<Unit>()
            val release = CompletableDeferred<Unit>()
            val cache = CompletedLogs(WorkspaceBuilds(origin) { request ->
                if (request.url.encodedPath == "/api/v2/workspacebuilds/first/logs") {
                    count.incrementAndGet()
                    started.complete(Unit)
                    release.await()
                    """[{"id":1,"output":"ok"}]"""
                } else "[]"
            })
            val initial = async { cache.get("first") }
            started.await()
            val concurrent = async { cache.get("first") }
            assertTrue(cache.get("second").isEmpty())
            release.complete(Unit)
            assertSame(initial.await(), concurrent.await())
            assertEquals("ok", cache.get("first").single().output)
            assertEquals(1, count.get())
        }
    }

    @Test fun `failed requests retry and successful empty logs expire after ten idle minutes or LRU eviction`() {
        var now = 0L
        val requests = AtomicInteger()
        val builds = WorkspaceBuilds(origin) {
            if (requests.incrementAndGet() == 1) throw HttpFailure(503)
            "[]"
        }
        val cache = CompletedLogs(builds) { now }
        assertThrows(HttpFailure::class.java) { runBlocking { cache.get("one") } }
        runBlocking {
            assertTrue(cache.get("one").isEmpty())
            now += TimeUnit.MINUTES.toNanos(9)
            cache.get("one")
            assertEquals(2, requests.get())
            now += TimeUnit.MINUTES.toNanos(10)
            cache.get("one")
            assertEquals(3, requests.get())
            repeat(4) { cache.get("other$it") }
            cache.get("one")
            assertEquals(8, requests.get())
            CompletedLogs(builds).get("one")
            assertEquals(9, requests.get())
        }
    }
}
