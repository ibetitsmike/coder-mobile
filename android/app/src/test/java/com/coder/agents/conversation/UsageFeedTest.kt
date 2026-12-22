package com.coder.agents.conversation

import com.coder.agents.auth.Account
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.Session
import com.coder.agents.auth.Tokens
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test

class UsageFeedTest {
    private val origin = "https://coder.example.com/".toHttpUrl()
    private val account = Account(origin, "client", origin, origin, "u", "tester", Tokens("access", "refresh"))
    private val period = """"period_start":"2026-01-05T00:00:00Z","period_end":"2026-02-09T00:00:00Z""""
    private val spendPath = "/api/v2/users/me/ai/spend"
    private val quotaPath = "/api/v2/organizations/coder/members/tester/workspace-quota"
    private val routes = mutableMapOf(
        "/api/v2/entitlements" to entitlements(true),
        spendPath to """{$period,"current_spend_micros":18400000}""",
        "$spendPath/organizations" to """{$period,"organization_id":"two","organizations":[
            {"organization":{"id":"one","name":"one"},"current_spend_micros":1000000},
            {"organization":{"id":"two","name":"two"},"current_spend_micros":3000000}]}""",
        "/api/v2/organizations" to """[{"id":"o","name":"other"},{"id":"c","name":"coder","is_default":true}]""",
        quotaPath to """{"credits_consumed":120,"budget":1000}""",
        "/api/v2/workspaces" to """{"count":5}""",
    )
    private val requests = CopyOnWriteArrayList<String>()
    private val feed = UsageFeed(Session(account, OAuth(OkHttpClient.Builder().addInterceptor { chain ->
        val url = chain.request().url
        requests.add(url.encodedPath)
        val body = routes[url.encodedPath]
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(if (body == null) 503 else 200)
            .message("").body((body ?: """{"message":"Down"}""").toResponseBody()).build()
    }.build())) {})

    private fun entitlements(aibridge: Boolean) =
        """{"has_license":true,"features":{"aibridge":{"entitlement":"entitled","enabled":$aibridge}}}"""

    @Test fun `spend follows the picked organization and the quota the default one`() = runBlocking {
        assertFalse(feed.hasUsage)
        feed.load()
        assertEquals("two", feed.menuSpend!!.organizationSelection!!.shown.id)
        feed.selectedOrganizationId = "one"
        assertEquals(1_000_000L, feed.menuSpend!!.spend!!.currentSpend)
        assertEquals(WorkspaceQuota(120, 1000), feed.quota)
        assertEquals(5, feed.workspaceCount)
    }

    @Test fun `a failed refresh keeps the last spend with its error and hides the quota`() = runBlocking {
        feed.load()
        assertNull(feed.spendError)
        routes.remove("$spendPath/organizations")
        routes.remove(quotaPath)
        feed.load()
        assertEquals(3_000_000L, feed.menuSpend!!.spend!!.currentSpend)
        assertEquals("Down", feed.spendError!!.message)
        assertNull(feed.quota)
    }

    @Test fun `an outage before the spend requests still marks the last spend as stale`() = runBlocking {
        feed.load()
        val entitlements = routes.remove("/api/v2/entitlements")!!
        feed.load()
        assertEquals(3_000_000L, feed.menuSpend!!.spend!!.currentSpend)
        assertEquals("Down", feed.spendError!!.message)
        routes["/api/v2/entitlements"] = entitlements
        feed.load()
        assertNull(feed.spendError)
    }

    @Test fun `without the feature there is no spend and an unused quota asks for no count`() = runBlocking {
        feed.load()
        routes["/api/v2/entitlements"] = entitlements(false)
        routes[quotaPath] = """{"credits_consumed":0,"budget":1000}"""
        requests.clear()
        feed.load()
        assertNull(feed.menuSpend)
        assertFalse(feed.hasUsage)
        assertEquals(listOf("/api/v2/entitlements", "/api/v2/organizations", quotaPath), requests)
    }

    @Test fun `one observer polls and the next takes over without loading again`() = runBlocking {
        val first = launch { feed.observe() }
        val second = launch { feed.observe() }
        withTimeout(6_000) { while (feed.workspaceCount == null) delay(10) }
        first.cancelAndJoin()
        delay(200)
        assertEquals(1, requests.count { it == spendPath })
        assertTrue(second.isActive)
        second.cancelAndJoin()
    }
}
