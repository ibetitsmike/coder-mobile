package com.coder.agents.news

import com.coder.agents.AlertRoute
import com.coder.agents.AppEntries
import com.coder.agents.AppLink
import com.coder.agents.IncomingShare
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppEntriesNormalStartTest {
    @Test fun `a plain start remains normal`() {
        val entries = AppEntries()
        assertTrue(entries.normalStart)
        entries.receive("android.intent.action.MAIN")
        assertTrue(entries.normalStart)
    }

    @Test fun `every kind of entry ends the normal start for the life of the object`() {
        val notification = AlertRoute.from("com.coder.agents.ALERT.00000000-0000-4000-8000-000000000001")
        val received = listOf<(AppEntries) -> Unit>(
            { it.receive("com.coder.agents.NEW_CHAT") },
            { it.receive(AppLink.Agents) },
            { it.receive(IncomingShare("text", emptyList())) },
            { it.receive(notification) },
        )
        received.forEach { receive ->
            val entries = AppEntries()
            assertTrue(entries.normalStart)
            receive(entries)
            assertFalse(entries.normalStart)
            entries.clear()
            assertFalse(entries.normalStart)
        }
    }
}
