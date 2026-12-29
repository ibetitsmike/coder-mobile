package com.coder.agents

import androidx.core.content.edit
import com.coder.agents.alerts.NotificationChoices
import com.coder.agents.alerts.NotificationKind
import com.coder.agents.alerts.backgroundMinutesKey
import com.coder.agents.alerts.defaultCheckMinutes
import com.coder.agents.auth.configuredKey
import com.coder.agents.news.FakeSharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountGateTest {
    @Test fun `new account setup stores default interval and notification choices`() {
        val prefs = FakeSharedPreferences()
        val choices = NotificationChoices(needsYou = false, working = false, finishes = true, lock = true)

        prefs.completeSetup(choices)

        assertTrue(prefs.getBoolean(configuredKey, false))
        assertEquals(defaultCheckMinutes, prefs.getInt(backgroundMinutesKey, 0))
        NotificationKind.entries.forEach {
            assertEquals(it.enabled(choices), prefs.getBoolean(it.key, false))
        }
    }

    @Test fun `setup preserves stored off interval`() {
        val prefs = FakeSharedPreferences()
        prefs.edit { putInt(backgroundMinutesKey, 0) }

        prefs.completeSetup(NotificationChoices())

        assertEquals(0, prefs.getInt(backgroundMinutesKey, -1))
    }

    @Test fun `setup preserves stored custom interval`() {
        val prefs = FakeSharedPreferences()
        prefs.edit { putInt(backgroundMinutesKey, 60) }

        prefs.completeSetup(NotificationChoices())

        assertEquals(60, prefs.getInt(backgroundMinutesKey, 0))
    }
}
