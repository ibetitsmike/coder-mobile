package com.coder.agents.automations

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AutomationFilterTest {
    private fun automation(
        name: String = "Deploy check",
        prompt: String = "Run checks",
        ownerName: String? = "Lena Meyer",
        ownerUsername: String? = "Lena_Dev",
        kind: String = "schedule",
        eventName: String? = null,
        enabled: Boolean = true,
    ): Automation {
        val row = JSONObject()
            .put("id", "0f000000-0000-4000-8000-000000000001")
            .put("organization_id", "0a000000-0000-4000-8000-000000000001")
            .put("owner_id", "0b000000-0000-4000-8000-000000000001")
            .put("name", name)
            .put("prompt", prompt)
            .put("kind", kind)
            .put("enabled", enabled)
        val owner = JSONObject()
        ownerName?.let { owner.put("name", it) }
        ownerUsername?.let { owner.put("username", it) }
        if (owner.length() > 0) row.put("owner", owner)
        if (kind == "mcp_event") {
            val event = JSONObject()
            eventName?.let { event.put("event_name", it) }
            row.put("event", event)
        }
        return requireNotNull(decodeAutomation(row))
    }

    @Test fun `search matches every field without regard to case`() {
        val row = automation(
            name = "Deploy Check",
            prompt = "Run Nightly Build",
            ownerName = "Lena Meyer",
            ownerUsername = "Lena_Dev",
            kind = "mcp_event",
            eventName = "Issue.Created",
        )
        val searches = listOf(
            "deploy", "DEPLOY",
            "nightly", "NIGHTLY",
            "lena meyer", "LENA MEYER",
            "lena_dev", "LENA_DEV",
            "mcp event", "MCP EVENT",
            "issue.created", "ISSUE.CREATED",
        )
        for (search in searches) assertTrue(search, AutomationFilter(search = search).matches(row))
        assertTrue(AutomationFilter(search = " \n  DePlOy \t ").matches(row))
        assertTrue(AutomationFilter(search = " \n\t ").matches(row))
        assertFalse(AutomationFilter(search = "missing").matches(row))
    }

    @Test fun `event search terms do not match a schedule`() {
        val row = automation()
        assertFalse(AutomationFilter(search = "mcp event").matches(row))
        assertFalse(AutomationFilter(search = "issue.created").matches(row))
    }

    @Test fun `missing searchable fields keep a row visible`() {
        val noUsername = automation(ownerUsername = null)
        assertTrue(AutomationFilter(search = "absent").matches(noUsername))

        val noEventName = automation(ownerUsername = "lena", kind = "mcp_event", eventName = null)
        assertTrue(AutomationFilter(search = "absent").matches(noEventName))
    }

    @Test fun `enabled and paused filters apply before search`() {
        val enabled = automation(name = "Deploy check", enabled = true)
        val paused = automation(name = "Deploy backup", enabled = false)

        assertTrue(AutomationFilter(enabled = true).matches(enabled))
        assertFalse(AutomationFilter(enabled = true).matches(paused))
        assertTrue(AutomationFilter(enabled = false).matches(paused))
        assertFalse(AutomationFilter(enabled = false).matches(enabled))

        val enabledSearch = AutomationFilter(search = "dep", enabled = true)
        assertTrue(enabledSearch.matches(enabled))
        assertFalse(enabledSearch.matches(paused))

        val pausedSearch = AutomationFilter(search = "backup", enabled = false)
        assertTrue(pausedSearch.matches(paused))
        assertFalse(pausedSearch.matches(enabled))
    }

    @Test fun `owner username is nil when empty and owner name fallback is unchanged`() {
        val row = automation(ownerName = "Lena Meyer", ownerUsername = "Lena_Dev")
        assertEquals("Lena_Dev", row.ownerUsername)
        assertEquals("Lena Meyer", row.ownerName)

        val empty = automation(ownerName = "Lena Meyer", ownerUsername = "")
        assertNull(empty.ownerUsername)
        assertEquals("Lena Meyer", empty.ownerName)

        val fallback = automation(ownerName = "", ownerUsername = "lena")
        assertEquals("lena", fallback.ownerName)
        assertEquals("lena", fallback.ownerUsername)
    }

    @Test fun `mine does not change local matching`() {
        val row = automation(ownerUsername = "somebody")
        assertTrue(AutomationFilter(search = "somebody", mine = true).matches(row))
        assertFalse(AutomationFilter(search = "absent", mine = true).matches(row))
    }
}
