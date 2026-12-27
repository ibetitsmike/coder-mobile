package com.coder.agents.automations

import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.Organization
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AutomationFeedTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val first = Organization("o1", "First", false)
    private val second = Organization("o2", "Second", false)

    private fun row(id: String, organization: String, owner: String = "owner") = JSONObject()
        .put("id", id).put("organization_id", organization).put("owner_id", owner)
        .put("name", id).put("kind", "schedule")

    private fun rows(vararg rows: JSONObject) = JSONArray().apply { rows.forEach(::put) }.toString()

    private fun path(organization: String) = "/api/experimental/organizations/$organization/chats/automations"

    private fun body(request: Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    private fun accessAnswer(request: Request): String {
        val checks = JSONObject(body(request)).getJSONObject("checks")
        return JSONObject().apply { for (key in checks.keys()) put(key, true) }.toString()
    }

    private fun feed(organizations: List<Organization>, send: suspend (Request) -> String) =
        AutomationFeed(origin, "viewer", send = send, organizations = { organizations })

    @Test fun `one organization fails without losing the other rows`() = runTest {
        var failFirst = false
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    if (failFirst) throw IOException("offline")
                    rows(row("first-1", first.id))
                }
                path(second.id) -> rows(row("second-${requests.count { it.url.encodedPath == path(second.id) }}", second.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.refresh()
        assertEquals(listOf("first-1", "second-1"), feed.rows.map { it.id })
        assertTrue(feed.loaded)
        assertTrue(feed.failures.isEmpty())
        failFirst = true
        feed.refresh()
        assertEquals(listOf("first-1", "second-2"), feed.rows.map { it.id })
        assertTrue(feed.failures[first.id] is IOException)
        assertFalse(feed.failures.containsKey(second.id))
        assertTrue(feed.loaded)
        val secondRequests = requests.count { it.url.encodedPath == path(second.id) }
        failFirst = false
        feed.retry(first.id)
        assertEquals(listOf("first-1", "second-2"), feed.rows.map { it.id })
        assertFalse(feed.failures.containsKey(first.id))
        assertEquals(secondRequests, requests.count { it.url.encodedPath == path(second.id) })
    }

    @Test fun `all missing organizations are unavailable but one missing is not`() = runTest {
        var firstMissing = true
        var secondMissing = true
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> if (firstMissing) throw HttpFailure(404) else rows(row("first", first.id))
                path(second.id) -> if (secondMissing) throw HttpFailure(404) else rows(row("second", second.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.refresh()
        assertTrue(feed.unavailable)
        assertTrue(feed.loaded)
        assertTrue(feed.failures.isEmpty())
        assertTrue(feed.rows.isEmpty())
        secondMissing = false
        feed.refresh()
        assertFalse(feed.unavailable)
        assertEquals(listOf("second"), feed.rows.map { it.id })
        firstMissing = false
        feed.refresh()
        assertEquals(listOf("first", "second"), feed.rows.map { it.id })
    }

    @Test fun `an answer for an old filter is dropped`() = runTest {
        var blockOld = false
        val oldGate = CompletableDeferred<Unit>()
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    if (blockOld && request.url.queryParameter("q") == null) oldGate.await()
                    if (request.url.queryParameter("q") == "new") rows(row("new", first.id))
                    else rows(row("old", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        assertEquals(listOf("old"), feed.rows.map { it.id })
        blockOld = true
        val oldRefresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        val change = backgroundScope.launch { feed.setFilter(AutomationFilter(search = "new")) }
        runCurrent()
        assertEquals(AutomationFilter(search = "new"), feed.filter)
        assertEquals(listOf("new"), feed.rows.map { it.id })
        oldGate.complete(Unit)
        oldRefresh.join()
        change.join()
        runCurrent()
        assertEquals(listOf("new"), feed.rows.map { it.id })
    }

    @Test fun `cancellation leaves the published state unchanged`() = runTest {
        var gate: CompletableDeferred<Unit>? = null
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    gate?.await()
                    rows(row("old", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        val oldRows = feed.rows
        val oldFailures = feed.failures
        val oldAccess = feed.access
        gate = CompletableDeferred()
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        refresh.cancelAndJoin()
        assertEquals(oldRows, feed.rows)
        assertEquals(oldFailures, feed.failures)
        assertEquals(oldAccess, feed.access)
        assertNull(feed.accessFailure)
        assertTrue(feed.loaded)
    }

    @Test fun `access is requested only for new owner organization pairs`() = runTest {
        var owner = "owner-1"
        var accessCalls = 0
        val checkKeys = mutableListOf<Set<String>>()
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    accessCalls++
                    val checks = JSONObject(body(request)).getJSONObject("checks")
                    checkKeys += checks.keys().asSequence().toSet()
                    accessAnswer(request)
                }
                path(first.id) -> rows(row("row-$owner", first.id, owner))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        feed.refresh()
        assertEquals(1, accessCalls)
        owner = "owner-2"
        feed.refresh()
        assertEquals(2, accessCalls)
        assertEquals(setOf("owner-2:o1:run", "owner-2:o1:update", "owner-2:o1:delete"), checkKeys[1])
        assertEquals(setOf("owner-1:o1", "owner-2:o1"), feed.access.keys)
    }

    @Test fun `failed access keeps rows and can be retried`() = runTest {
        var failAccess = true
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    if (failAccess) throw IOException("access offline")
                    accessAnswer(request)
                }
                path(first.id) -> rows(row("row", first.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        assertEquals(listOf("row"), feed.rows.map { it.id })
        assertTrue(feed.accessFailure is IOException)
        assertTrue(feed.access.isEmpty())
        failAccess = false
        feed.retryAccess()
        assertNull(feed.accessFailure)
        assertEquals(setOf("owner:o1"), feed.access.keys)
        assertEquals(listOf("row"), feed.rows.map { it.id })
    }

    @Test fun `two simultaneous refreshes send one list request`() = runTest {
        val gate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    gate.await()
                    rows(row("row", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        val firstRefresh = backgroundScope.launch { feed.refresh() }
        val secondRefresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        assertEquals(1, listCalls)
        gate.complete(Unit)
        firstRefresh.join()
        secondRefresh.join()
        runCurrent()
        assertEquals(1, listCalls)
        assertEquals(listOf("row"), feed.rows.map { it.id })
    }

    @Test fun `poll refreshes again after thirty seconds`() = runTest {
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    rows(row("row-$listCalls", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        val polling = backgroundScope.launch { feed.poll() }
        runCurrent()
        assertEquals(1, listCalls)
        advanceTimeBy(29_999)
        runCurrent()
        assertEquals(1, listCalls)
        advanceTimeBy(1)
        runCurrent()
        assertEquals(2, listCalls)
        polling.cancelAndJoin()
    }

    @Test fun `organization selection limits requests and rows`() = runTest {
        val requested = mutableListOf<String>()
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    requested += first.id
                    rows(row("first", first.id))
                }
                path(second.id) -> {
                    requested += second.id
                    rows(row("second", second.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.setOrganization(second.id)
        assertEquals(listOf(second.id), requested)
        assertEquals(listOf("second"), feed.rows.map { it.id })
        feed.setOrganization(null)
        assertEquals(listOf(second.id, first.id, second.id), requested)
        assertEquals(listOf("first", "second"), feed.rows.map { it.id })
    }
}
