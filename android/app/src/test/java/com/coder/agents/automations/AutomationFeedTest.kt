package com.coder.agents.automations

import androidx.compose.runtime.derivedStateOf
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

    private fun enabledRow(id: String, organization: String, enabled: Boolean = true) =
        row(id, organization).put("enabled", enabled)

    private fun rows(vararg rows: JSONObject) = JSONArray().apply { rows.forEach(::put) }.toString()

    private fun path(organization: String) = "/api/experimental/organizations/$organization/chats/automations"

    private fun body(request: Request): String = Buffer().also { request.body!!.writeTo(it) }.readUtf8()

    private fun accessAnswer(request: Request): String {
        val checks = JSONObject(body(request)).getJSONObject("checks")
        return JSONObject().apply { for (key in checks.keys()) put(key, true) }.toString()
    }

    private fun feed(organizations: List<Organization>, send: suspend (Request) -> String) =
        AutomationFeed(origin, send = send, organizations = { organizations })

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
        feed.filter = AutomationFilter(search = "new")
        val change = backgroundScope.launch { feed.refresh() }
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

    @Test fun `failed access keeps rows and a refresh retries it`() = runTest {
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
        feed.refresh()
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
        feed.refresh()
        assertEquals(listOf(first.id, second.id), requested)
        assertEquals(listOf("first", "second"), feed.rows.map { it.id })
        feed.organization = second.id
        assertEquals(listOf("second"), feed.rows.map { it.id })
        assertEquals(listOf(first.id, second.id), requested)
        feed.refresh()
        assertEquals(listOf(first.id, second.id, second.id), requested)
        assertEquals(listOf("second"), feed.rows.map { it.id })
        feed.organization = null
        assertEquals(listOf("first", "second"), feed.rows.map { it.id })
        assertEquals(listOf(first.id, second.id, second.id), requested)
        feed.refresh()
        assertEquals(listOf(first.id, second.id, second.id, first.id, second.id), requested)
        assertEquals(listOf("first", "second"), feed.rows.map { it.id })
    }

    @Test fun `one organization shows rows while another is still waiting`() = runTest {
        val gate = CompletableDeferred<Unit>()
        var accessCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    accessCalls++
                    accessAnswer(request)
                }
                path(first.id) -> rows(row("first", first.id))
                path(second.id) -> {
                    gate.await()
                    rows(row("second", second.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        assertEquals(listOf("first"), feed.rows.map { it.id })
        assertFalse(feed.loaded)
        assertEquals(0, accessCalls)
        gate.complete(Unit)
        refresh.join()
        runCurrent()
        assertEquals(listOf("first", "second"), feed.rows.map { it.id })
        assertTrue(feed.loaded)
        assertEquals(1, accessCalls)
    }

    @Test fun `organization request failure is stored and a later refresh recovers`() = runTest {
        var failOrganizations = true
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(row("row", first.id))
                else -> error(request.url.toString())
            }
        }
        val feed = AutomationFeed(origin, send = send, organizations = {
            if (failOrganizations) throw IOException("organizations offline")
            listOf(first)
        })
        feed.refresh()
        assertTrue(feed.organizationsFailure is IOException)
        assertTrue(feed.rows.isEmpty())
        assertFalse(feed.loaded)
        failOrganizations = false
        feed.refresh()
        assertNull(feed.organizationsFailure)
        assertEquals(listOf("row"), feed.rows.map { it.id })
        assertTrue(feed.loaded)
    }

    @Test fun `organization request failure keeps known organizations`() = runTest {
        var failOrganizations = false
        var organizationCalls = 0
        var value = "before"
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(row(value, first.id))
                else -> error(request.url.toString())
            }
        }
        val feed = AutomationFeed(origin, send = send, organizations = {
            organizationCalls++
            if (failOrganizations) throw IOException("organizations offline")
            listOf(first)
        })
        feed.refresh()
        failOrganizations = true
        value = "after"
        feed.refresh()
        assertEquals(2, organizationCalls)
        assertNull(feed.organizationsFailure)
        assertEquals(listOf("after"), feed.rows.map { it.id })
    }

    @Test fun `first answer for a new filter removes old rows on failure`() = runTest {
        var newFilter = false
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    if (newFilter) throw IOException("new filter failed")
                    rows(row("old", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        assertEquals(listOf("old"), feed.rows.map { it.id })
        newFilter = true
        feed.filter = AutomationFilter(search = "new")
        assertEquals(listOf("old"), feed.rows.map { it.id })
        feed.refresh()
        assertTrue(feed.rows.isEmpty())
        assertTrue(feed.failures[first.id] is IOException)
    }

    @Test fun `a canceled first refresh lets the second refresh load`() = runTest {
        val firstGate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    if (listCalls == 1) firstGate.await()
                    rows(row("row-$listCalls", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        val firstRefresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        val secondRefresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        assertEquals(1, listCalls)
        firstRefresh.cancelAndJoin()
        runCurrent()
        secondRefresh.join()
        runCurrent()
        assertEquals(2, listCalls)
        assertEquals(listOf("row-2"), feed.rows.map { it.id })
    }

    @Test fun `default organization is first and names ignore case`() = runTest {
        val default = Organization("default", "Zulu", true)
        val alpha = Organization("alpha", "alpha", false)
        val beta = Organization("beta", "Beta", false)
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(default.id) -> rows(row("default-row", default.id))
                path(alpha.id) -> rows(row("alpha-row", alpha.id))
                path(beta.id) -> rows(row("beta-row", beta.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(beta, alpha, default), send)
        feed.refresh()
        assertEquals(listOf(default, alpha, beta), feed.organizations)
        assertEquals(listOf("default-row", "alpha-row", "beta-row"), feed.rows.map { it.id })
    }

    @Test fun `find returns a row or distinguishes deleted and unavailable`() = runTest {
        var getMissing = false
        var listMode = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "${path(first.id)}/row" -> {
                    if (getMissing) throw HttpFailure(404)
                    row("row", first.id).toString()
                }
                path(first.id) -> when (listMode) {
                    0 -> rows(row("row", first.id))
                    1 -> rows(row("other", first.id))
                    else -> throw HttpFailure(404)
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        val direct = feed.find(first.id, "row") as AutomationFeed.Found.Row
        assertEquals("row", direct.automation.id)
        getMissing = true
        val listed = feed.find(first.id, "row") as AutomationFeed.Found.Row
        assertEquals("row", listed.automation.id)
        listMode = 1
        assertEquals(AutomationFeed.Found.Deleted, feed.find(first.id, "row"))
        listMode = 2
        assertEquals(AutomationFeed.Found.Unavailable, feed.find(first.id, "row"))
    }

    @Test fun `find throws other request failures`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "${path(first.id)}/row" -> throw HttpFailure(500)
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        try {
            feed.find(first.id, "row")
            fail("Expected the request failure")
        } catch (e: HttpFailure) {
            assertEquals(500, e.status)
        }
    }

    @Test fun `observed rows follow organization changes`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(row("first", first.id))
                path(second.id) -> rows(row("second", second.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.refresh()
        val shown = derivedStateOf { feed.rows.map { it.id } }
        assertEquals(listOf("first", "second"), shown.value)
        feed.organization = second.id
        assertEquals(listOf("second"), shown.value)
    }

    @Test fun `failures include only the shown organizations`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                path(first.id), path(second.id) -> throw IOException("offline")
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.refresh()
        assertEquals(setOf(first.id, second.id), feed.failures.keys)
        feed.organization = second.id
        assertEquals(setOf(second.id), feed.failures.keys)
    }

    @Test fun `access failure clears when no unknown pairs remain`() = runTest {
        var empty = false
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> throw IOException("access offline")
                path(first.id) -> if (empty) rows() else rows(row("row", first.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        assertTrue(feed.accessFailure is IOException)
        empty = true
        feed.refresh()
        assertNull(feed.accessFailure)
    }

    @Test fun `replace and remove only change stored rows`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(row("one", first.id), row("two", first.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        val one = feed.rows.first { it.id == "one" }
        val before = requests.size
        feed.replace(one.copy(name = "changed"))
        assertEquals(listOf("changed", "two"), feed.rows.map { it.name })
        feed.remove(AutomationRef(one.organizationId, one.id))
        assertEquals(listOf("two"), feed.rows.map { it.id })
        assertEquals(before, requests.size)
    }

    @Test fun `client filters rows from an answer that ignores the filter`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(
                    row("deploy", first.id).put("enabled", true)
                        .put("owner", JSONObject().put("username", "deploy")),
                    row("backup", first.id).put("enabled", false)
                        .put("owner", JSONObject().put("username", "backup")),
                )
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.filter = AutomationFilter(search = " DEP ")
        feed.refresh()
        assertEquals(listOf("deploy"), feed.rows.map { it.id })

        feed.filter = AutomationFilter(search = "dep", enabled = false)
        feed.refresh()
        assertTrue(feed.rows.isEmpty())

        feed.filter = AutomationFilter()
        feed.refresh()
        assertEquals(listOf("deploy", "backup"), feed.rows.map { it.id })
    }

    @Test fun `replace removes a row that no longer matches the search`() = runTest {
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(
                    row("deploy", first.id)
                        .put("owner", JSONObject().put("username", "owner")),
                )
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.filter = AutomationFilter(search = "deploy")
        feed.refresh()
        feed.replace(feed.rows.single().copy(name = "Backup"))
        assertTrue(feed.rows.isEmpty())
    }

    @Test fun `replace removes a row that no longer fits the enabled filter`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(enabledRow("one", first.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.filter = AutomationFilter(enabled = true)
        feed.refresh()
        val one = feed.rows.single()
        val before = requests.size
        feed.replace(one.copy(enabled = false))
        assertTrue(feed.rows.isEmpty())
        assertEquals(before, requests.size)
    }

    @Test fun `a stale list cannot restore a replaced row`() = runTest {
        val gate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    when (listCalls) {
                        1 -> rows(enabledRow("one", first.id), enabledRow("two", first.id))
                        2 -> {
                            gate.await()
                            rows(enabledRow("one", first.id).put("name", "stale"), enabledRow("two", first.id))
                        }
                        else -> rows(enabledRow("one", first.id).put("name", "fresh"), enabledRow("two", first.id))
                    }
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        assertEquals(2, listCalls)
        feed.replace(feed.rows.first { it.id == "one" }.copy(name = "local"))
        assertEquals("local", feed.rows.first { it.id == "one" }.name)
        gate.complete(Unit)
        refresh.join()
        runCurrent()
        assertEquals(3, listCalls)
        assertEquals("fresh", feed.rows.first { it.id == "one" }.name)
    }

    @Test fun `a stale list cannot restore a removed row`() = runTest {
        val gate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    when (listCalls) {
                        1 -> rows(row("one", first.id), row("two", first.id))
                        2 -> {
                            gate.await()
                            rows(row("one", first.id), row("two", first.id))
                        }
                        else -> rows(row("two", first.id))
                    }
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        feed.remove(AutomationRef(first.id, "one"))
        assertEquals(listOf("two"), feed.rows.map { it.id })
        gate.complete(Unit)
        refresh.join()
        runCurrent()
        assertEquals(3, listCalls)
        assertEquals(listOf("two"), feed.rows.map { it.id })
    }

    @Test fun `a stale enabled list cannot restore a paused replacement`() = runTest {
        val gate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    when (listCalls) {
                        1, 2 -> {
                            if (listCalls == 2) gate.await()
                            rows(enabledRow("one", first.id))
                        }
                        else -> rows()
                    }
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.filter = AutomationFilter(enabled = true)
        feed.refresh()
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        feed.replace(feed.rows.single().copy(enabled = false))
        assertTrue(feed.rows.isEmpty())
        gate.complete(Unit)
        refresh.join()
        runCurrent()
        assertEquals(3, listCalls)
        assertTrue(feed.rows.isEmpty())
    }

    @Test fun `replace and remove update an organization that is not shown`() = runTest {
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> rows(row("first", first.id))
                path(second.id) -> rows(row("second", second.id))
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.refresh()
        val secondRow = feed.rows.single { it.organizationId == second.id }
        feed.organization = first.id
        val before = requests.size
        feed.replace(secondRow.copy(name = "hidden change"))
        assertEquals(listOf("first"), feed.rows.map { it.id })
        feed.organization = null
        assertEquals("hidden change", feed.rows.single { it.id == "second" }.name)
        feed.remove(AutomationRef(second.id, secondRow.id))
        assertEquals(listOf("first"), feed.rows.map { it.id })
        assertEquals(before, requests.size)
    }

    @Test fun `a stale list is dropped as a whole before it is retried`() = runTest {
        val staleGate = CompletableDeferred<Unit>()
        val freshGate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    when (listCalls) {
                        1 -> rows(row("one", first.id), row("two", first.id))
                        2 -> {
                            staleGate.await()
                            rows(
                                row("one", first.id).put("name", "stale-one"),
                                row("two", first.id).put("name", "stale-two"),
                            )
                        }
                        else -> {
                            freshGate.await()
                            rows(
                                row("one", first.id).put("name", "fresh-one"),
                                row("two", first.id).put("name", "fresh-two"),
                            )
                        }
                    }
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        feed.replace(feed.rows.first { it.id == "one" }.copy(name = "local"))
        staleGate.complete(Unit)
        runCurrent()
        assertEquals(3, listCalls)
        assertEquals(listOf("local", "two"), feed.rows.map { it.name })
        assertTrue(feed.failures.isEmpty())
        freshGate.complete(Unit)
        refresh.join()
        runCurrent()
        assertEquals(listOf("fresh-one", "fresh-two"), feed.rows.map { it.name })
    }

    @Test fun `a stale failure is dropped before the organization is asked again`() = runTest {
        val staleGate = CompletableDeferred<Unit>()
        val freshGate = CompletableDeferred<Unit>()
        var listCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listCalls++
                    when (listCalls) {
                        1 -> rows(row("one", first.id))
                        2 -> {
                            staleGate.await()
                            throw IOException("stale failure")
                        }
                        else -> {
                            freshGate.await()
                            rows(row("one", first.id).put("name", "fresh"))
                        }
                    }
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        feed.replace(feed.rows.single().copy(name = "local"))
        staleGate.complete(Unit)
        runCurrent()
        assertEquals(3, listCalls)
        assertEquals(listOf("local"), feed.rows.map { it.name })
        assertTrue(feed.failures.isEmpty())
        freshGate.complete(Unit)
        refresh.join()
        runCurrent()
        assertEquals(listOf("fresh"), feed.rows.map { it.name })
        assertTrue(feed.failures.isEmpty())
    }

    @Test fun `checkAccess asks once for an unknown pair without a list`() = runTest {
        val requests = mutableListOf<Request>()
        val automation = requireNotNull(decodeAutomation(row("row", first.id)))
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.checkAccess(automation)
        feed.checkAccess(automation)
        assertEquals(listOf("/api/v2/authcheck"), requests.map { it.url.encodedPath })
        assertEquals(setOf("owner:o1"), feed.access.keys)
    }

    @Test fun `checkAccess stores a failure and retries the unknown pair`() = runTest {
        var fail = true
        var calls = 0
        val automation = requireNotNull(decodeAutomation(row("row", first.id)))
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    calls++
                    if (fail) throw IOException("access offline")
                    accessAnswer(request)
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.checkAccess(automation)
        assertTrue(feed.accessFailure is IOException)
        assertTrue(feed.access.isEmpty())
        fail = false
        feed.checkAccess(automation)
        assertNull(feed.accessFailure)
        assertEquals(setOf("owner:o1"), feed.access.keys)
        assertEquals(2, calls)
    }

    @Test fun `checkAccess keeps its answer when the filter changes`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val automation = requireNotNull(decodeAutomation(row("row", first.id)))
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    gate.await()
                    accessAnswer(request)
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        val check = backgroundScope.launch { feed.checkAccess(automation) }
        runCurrent()
        feed.filter = AutomationFilter(search = "new")
        gate.complete(Unit)
        check.join()
        assertEquals(setOf("owner:o1"), feed.access.keys)
        assertNull(feed.accessFailure)
    }

    @Test fun `checkAccess is independent of a running list pass`() = runTest {
        val listGate = CompletableDeferred<Unit>()
        var accessCalls = 0
        val automation = requireNotNull(decodeAutomation(row("row", first.id)))
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> {
                    accessCalls++
                    accessAnswer(request)
                }
                path(first.id) -> {
                    listGate.await()
                    rows(row("row", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        val check = backgroundScope.launch { feed.checkAccess(automation) }
        runCurrent()
        assertEquals(1, accessCalls)
        assertEquals(setOf("owner:o1"), feed.access.keys)
        listGate.complete(Unit)
        refresh.join()
        check.join()
    }


    @Test fun `reload reads again after a pass read the organization`() = runTest {
        val secondGate = CompletableDeferred<Unit>()
        val listRequests = mutableListOf<Request>()
        var blockSecond = false
        var firstCalls = 0
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listRequests += request
                    firstCalls++
                    rows(row("first-$firstCalls", first.id))
                }
                path(second.id) -> {
                    listRequests += request
                    if (blockSecond) secondGate.await()
                    rows(row("second", second.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first, second), send)
        feed.refresh()
        assertEquals(1, firstCalls)

        blockSecond = true
        val refresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        assertEquals(2, firstCalls)
        val reloading = backgroundScope.launch { feed.reload(first.id) }
        runCurrent()
        assertEquals(2, firstCalls)
        secondGate.complete(Unit)
        refresh.join()
        reloading.join()
        runCurrent()

        assertEquals(3, firstCalls)
        assertEquals(3, listRequests.count { it.url.encodedPath == path(first.id) })
        assertEquals("first-3", feed.rows.single { it.organizationId == first.id }.id)
    }

    @Test fun `reload follows a replacement pass`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val listRequests = mutableListOf<Request>()
        var block = false
        val send: suspend (Request) -> String = { request ->
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> accessAnswer(request)
                path(first.id) -> {
                    listRequests += request
                    if (block && request.url.queryParameter("q") == null) gate.await()
                    if (request.url.queryParameter("q") == "new") rows(row("new", first.id))
                    else rows(row("old", first.id))
                }
                else -> error(request.url.toString())
            }
        }
        val feed = feed(listOf(first), send)
        feed.refresh()

        block = true
        val oldRefresh = backgroundScope.launch { feed.refresh() }
        runCurrent()
        feed.filter = AutomationFilter(search = "new")
        val reloading = backgroundScope.launch { feed.reload(first.id) }
        runCurrent()
        gate.complete(Unit)
        oldRefresh.join()
        reloading.join()
        runCurrent()

        assertEquals("new", listRequests.last().url.queryParameter("q"))
        assertEquals(listOf("new"), feed.rows.map { it.id })
    }


}
