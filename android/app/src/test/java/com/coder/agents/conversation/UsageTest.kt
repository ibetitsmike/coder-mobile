package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import java.time.Instant
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class UsageTest {
    // site/src/utils/budget.ts thresholds, as UsageKit ports them.
    @Test fun `severity is normal below eighty five percent of the budget`() {
        assertEquals(UsageSeverity.Normal, usageSeverity(84.999, 100.0))
        assertEquals(UsageSeverity.Normal, usageSeverity(0.0, 100.0))
    }

    @Test fun `severity warns from eighty five percent and exceeds at the budget`() {
        assertEquals(UsageSeverity.Warning, usageSeverity(85.0, 100.0))
        assertEquals(UsageSeverity.Warning, usageSeverity(99.0, 100.0))
        assertEquals(UsageSeverity.Exceeded, usageSeverity(100.0, 100.0))
        assertEquals(UsageSeverity.Exceeded, usageSeverity(120.0, 100.0))
    }

    @Test fun `a zero budget is exceeded even unused and a negative one shows normal`() {
        assertEquals(UsageSeverity.Exceeded, usageSeverity(0.0, 0.0))
        assertEquals(UsageSeverity.Normal, usageSeverity(5.0, -1.0))
        assertEquals(UsageSeverity.Normal, usageSeverity(Double.NaN, 100.0))
        assertEquals(UsageSeverity.Normal, usageSeverity(5.0, Double.POSITIVE_INFINITY))
    }

    @Test fun `progress is clamped and a zero budget reads as full`() {
        assertEquals(100.0, usageProgressPercentage(0.0, 0.0), 0.0)
        assertEquals(0.0, usageProgressPercentage(5.0, -1.0), 0.0)
        assertEquals(12.5, usageProgressPercentage(25.0, 200.0), 0.0)
        assertEquals(100.0, usageProgressPercentage(300.0, 200.0), 0.0)
    }

    @Test fun `a negative spend or limit cannot be shown`() {
        assertNull(viewedSpend(-1L, AIBudgetLimit(100L, "user")))
        assertNull(viewedSpend(10L, AIBudgetLimit(-100L, "user")))
        assertEquals(ViewedSpend(10L, null), viewedSpend(10L, null))
        assertEquals(ViewedSpend(10L, 100L), viewedSpend(10L, AIBudgetLimit(100L, "group")))
    }

    @Test fun `an unlimited spend reads as normal and never exceeded`() {
        val unlimited = ViewedSpend(100_000_000L, null)
        assertEquals(UsageSeverity.Normal, unlimited.severity)
        assertFalse(unlimited.isExceeded)
        val exceeded = ViewedSpend(100L, 90L)
        assertEquals(UsageSeverity.Exceeded, exceeded.severity)
        assertTrue(exceeded.isExceeded)
    }

    // The shared choice between site-wide and per-organization spend.
    @Test fun `a single organization or none falls back to the site wide spend`() {
        val site = UserAISpend(START, END, AIBudgetLimit(50_000_000L, "group"), 18_000_000L)
        assertNull(usageMenuSpend(null, null, null))
        assertNull(usageMenuSpend(null, oneOrganization(), null))
        val menu = usageMenuSpend(site, oneOrganization(), "org-1")
        assertNull(menu!!.organizationSelection)
        assertEquals(18_000_000L, menu.spend!!.currentSpend)
    }

    @Test fun `users in more than one organization see the picked organization`() {
        val menu = usageMenuSpend(null, twoOrganizations(), "org-2")
        val selection = menu!!.organizationSelection!!
        assertEquals(listOf("org-1", "org-2"), selection.organizations.map { it.id })
        assertEquals("org-2", selection.shown.id)
        assertEquals(3_000_000L, menu.spend!!.currentSpend)
    }

    @Test fun `an unpicked organization falls back to organization_id then the first`() {
        val orgs = twoOrganizations()
        assertEquals("org-2", usageMenuSpend(null, orgs, null)!!.organizationSelection!!.shown.id)
        assertEquals("org-1", usageMenuSpend(null, orgs.copy(organizationId = null), null)!!
            .organizationSelection!!.shown.id)
        assertEquals("org-1", usageMenuSpend(null, orgs.copy(organizationId = "org-9"), null)!!
            .organizationSelection!!.shown.id)
    }

    @Test fun `an unknown picked organization falls back to organization_id`() {
        assertEquals("org-2", usageMenuSpend(null, twoOrganizations(), "org-9")!!
            .organizationSelection!!.shown.id)
    }

    @Test fun `the quota section shows only while credits are consumed`() {
        assertNull(quotaSection(null, 5))
        assertNull(quotaSection(WorkspaceQuota(0L, 1000L), 5))
        assertNull(quotaSection(WorkspaceQuota(120L, -1L), 5))
        assertEquals(WorkspaceQuota(120L, 1000L) to null, quotaSection(WorkspaceQuota(120L, 1000L), null))
        assertEquals(WorkspaceQuota(120L, 1000L) to null, quotaSection(WorkspaceQuota(120L, 1000L), -1))
        assertEquals(WorkspaceQuota(120L, 1000L) to 5, quotaSection(WorkspaceQuota(120L, 1000L), 5))
    }

    @Test fun `ai spend decodes period budget and spend`() {
        val spend = decodeAISpend(siteJson(18_400_000L, 50_000_000L))
        assertEquals(START, spend.periodStart)
        assertEquals(END, spend.periodEnd)
        assertEquals(AIBudgetLimit(50_000_000L, "group"), spend.effectiveBudget)
        assertEquals(18_400_000L, spend.currentSpendMicros)
    }

    @Test fun `ai spend without a period is unreadable`() {
        assertThrows(JSONException::class.java) { decodeAISpend("""{"current_spend_micros":1}""") }
        assertNull(decodeAIBudget(JSONObject("""{"current_spend_micros":1}""")))
    }

    @Test fun `an organization without a display name falls back to its name`() {
        val spend = decodeOrganizationsAISpend(twoOrganizationsJson())
        assertEquals("two", spend.organizations[1].title)
        assertEquals("One", spend.organizations[0].title)
        assertEquals("org-2", spend.organizationId)
        assertEquals(2, spend.organizations.size)
    }

    @Test fun `workspace quota and count decode`() {
        assertEquals(WorkspaceQuota(120L, 1000L), decodeWorkspaceQuota("""{"credits_consumed":120,"budget":1000}"""))
        assertEquals(5, decodeWorkspaceCount("""{"count":5}"""))
    }

    @Test fun `a refresh failure keeps the api message or reads as unknown`() {
        assertEquals("rate limited", usageError(HttpFailure(429, "rate limited")).message)
        assertNull(usageError(IOException()).message)
    }

    @Test fun `budget amounts drop cents unless present`() {
        assertEquals("$5", formatBudgetUSD(5_000_000L))
        assertEquals("$5.5", formatBudgetUSD(5_500_000L))
        assertEquals("$5.46", formatBudgetUSD(5_456_789L))
        assertEquals("$0", formatBudgetUSD(0L))
    }

    @Test fun `costs keep two decimals and sub cents keep four`() {
        assertEquals("$1.23", formatCostMicros(1_234_567L))
        assertEquals("$0.00", formatCostMicros(0L))
        assertEquals("$0.01", formatCostMicros(10_000L))
        assertEquals("$0.0030", formatCostMicros(3_000L))
        assertEquals("-$1.23", formatCostMicros(-1_234_567L))
        assertEquals("$1,234.57", formatCostMicros(1_234_567_890L))
    }

    @Test fun `counts and period labels format for the united states`() {
        assertEquals("1,234,567", formatUsageNumber(1_234_567L))
        assertEquals("0", formatUsageNumber(0L))
        assertEquals("February 9, 2026", formatSpendPeriodEnd(END))
        assertEquals("January 5 - February 9, 2026", formatSpendPeriodLabel(START, END))
    }

    private val START = Instant.parse("2026-01-05T00:00:00Z")
    private val END = Instant.parse("2026-02-09T00:00:00Z")

    private fun siteJson(spend: Long, limit: Long?) = """{"user_id":"u","effective_group_id":null,
        "effective_budget":${limit?.let { """{"spend_limit_micros":$it,"limit_source":"group"}""" } ?: "null"},
        "period_start":"2026-01-05T00:00:00Z","period_end":"2026-02-09T00:00:00Z","current_spend_micros":$spend}"""

    private fun twoOrganizationsJson() = """{"period_start":"2026-01-05T00:00:00Z",
        "period_end":"2026-02-09T00:00:00Z","organization_id":"org-2","organizations":[
        {"organization":{"id":"org-1","name":"one","display_name":"One"},
         "effective_budget":{"spend_limit_micros":10000000,"limit_source":"user"},"current_spend_micros":1000000},
        {"organization":{"id":"org-2","name":"two"},
         "effective_budget":{"spend_limit_micros":20000000,"limit_source":"group"},"current_spend_micros":3000000}]}"""

    private fun twoOrganizations() = decodeOrganizationsAISpend(twoOrganizationsJson())

    private fun oneOrganization() = OrganizationsAISpend(START, END, "org-1", listOf(
        SpendOrganization("org-1", "One", AIBudgetLimit(10_000_000L, "user"), 1_000_000L)))
}
