package com.coder.agents.conversation

import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class CapacityNoticeTest {
    private fun notice(licensed: Boolean, hours: String = "", admin: Boolean = false) = CapacityNotice.decode(
        JSONObject("""{"has_license":$licensed,"features":{"agent_runtime_hours":{$hours}}}"""), admin)

    @Test fun `names the limit that was reached`() {
        assertEquals(CapacityLimit.Community, notice(licensed = false).limit)
        assertEquals(CapacityLimit.License, notice(licensed = true).limit)
        assertEquals(CapacityLimit.AgentHours(500), notice(true, """"enabled":true,"actual":500,"hard_limit":500""").limit)
        assertEquals(CapacityLimit.AgentHours(500), notice(true, """"enabled":true,"actual":612,"hard_limit":500""").limit)
    }

    @Test fun `hours count only when enabled, limited and used up`() {
        for (hours in listOf(""""enabled":true,"actual":499,"hard_limit":500""", """"enabled":false,"actual":500,"hard_limit":500""",
            """"enabled":true,"actual":500""", """"enabled":true,"hard_limit":500""", """"enabled":true,"actual":5,"hard_limit":null""")) {
            assertEquals(hours, CapacityLimit.License, notice(true, hours).limit)
        }
    }

    @Test fun `offers the trial or sales only to someone who manages licenses`() {
        assertEquals(CapacityAction.LearnMore, notice(licensed = false).action)
        assertEquals(CapacityAction.LearnMore, notice(licensed = true).action)
        assertEquals(CapacityAction.StartTrial, notice(licensed = false, admin = true).action)
        assertEquals(CapacityAction.ContactSales, notice(licensed = true, admin = true).action)
    }

    @Test fun `the permission check reads licenses`() {
        val request = "https://coder.example.com/".toHttpUrl().licensePermission()
        val body = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
        assertEquals("/api/v2/authcheck", request.url.encodedPath)
        val check = JSONObject(body).getJSONObject("checks").getJSONObject(viewLicenses)
        assertEquals("read", check.getString("action"))
        assertEquals("license", check.getJSONObject("object").getString("resource_type"))
    }
}
