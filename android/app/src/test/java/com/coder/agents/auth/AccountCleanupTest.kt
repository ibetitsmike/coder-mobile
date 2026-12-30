package com.coder.agents.auth

import androidx.core.content.edit
import com.coder.agents.alerts.NotificationKind
import com.coder.agents.news.FakeSharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountCleanupTest {
    @Test fun `settings stay while account state is removed`() {
        val prefs = FakeSharedPreferences()
        accountSettings.forEach { key -> prefs.edit { putString(key, "kept") } }
        val transient = setOf(
            "agents.right-panel-tabs.chat",
            "agents.default-terminal-reconnection-token.chat",
            "project-scope.name",
            "workspaces.pending-starts",
            "background_destinations",
        )
        transient.forEach { key -> prefs.edit { putString(key, "state") } }

        prefs.keepSettings()

        assertEquals(accountSettings, prefs.all.keys)
    }

    @Test fun `every notification kind has a retained setting`() {
        assertTrue(accountSettings.containsAll(NotificationKind.entries.map { it.key }))
    }
}
