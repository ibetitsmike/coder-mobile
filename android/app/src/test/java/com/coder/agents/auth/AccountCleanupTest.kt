package com.coder.agents.auth

import androidx.core.content.edit
import com.coder.agents.news.FakeSharedPreferences
import com.coder.agents.testAccount
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountCleanupTest {
    @Test fun `settings stay while account state is removed`() {
        val prefs = FakeSharedPreferences()
        accountSettings.forEach { key -> prefs.edit { putString(key, "kept") } }
        val transient = setOf(
            "agents.overview-card-collapsed-sections",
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

    @Test fun `startup keeps saved and recent credential files only`() {
        val saved = testAccount(origin = "https://saved.example.com/".toHttpUrl())
        val removed = testAccount(origin = "https://removed.example.com/".toHttpUrl())
        val recent = testAccount(origin = "https://recent.example.com/".toHttpUrl())
        val unknown = testAccount(origin = "https://unknown.example.com/".toHttpUrl())
        val kept = listOf(
            credentialFileName(sessionKey),
            credentialFileName(draftsKey(saved)),
            credentialFileName(registrationKey(saved.origin)),
            credentialFileName(registrationKey(recent.origin)),
        )
        val removedDraft = credentialFileName(draftsKey(removed))
        val unknownRegistration = credentialFileName(registrationKey(unknown.origin))
        val session = credentialFileName(sessionKey)
        val names = kept + listOf(
            removedDraft,
            "$removedDraft.new",
            "$removedDraft.bak",
            unknownRegistration,
            "notes",
            "copies",
            "$session.tmp",
            "$session.new",
        )

        val fileAges = names.associateWith { 8 * 24 * 60 * 60 * 1000L }
        val deleted = credentialFilesToDelete(names, listOf(saved), listOf(recent.origin), fileAges)

        assertEquals(setOf(removedDraft, "$removedDraft.new", "$removedDraft.bak", unknownRegistration), deleted)
        assertTrue(kept.all { it !in deleted })
    }

    @Test fun `unknown credential files are removed only after a week`() {
        val saved = testAccount(origin = "https://saved.example.com/".toHttpUrl())
        val sixDays = credentialFileName(registrationKey("https://six.example.com/".toHttpUrl()))
        val eightDays = credentialFileName(registrationKey("https://eight.example.com/".toHttpUrl()))
        val knownOld = credentialFileName(registrationKey(saved.origin))
        val names = listOf(sixDays, eightDays, knownOld)
        val fileAges = mapOf(
            sixDays to 6 * 24 * 60 * 60 * 1000L,
            eightDays to 8 * 24 * 60 * 60 * 1000L,
            knownOld to 8 * 24 * 60 * 60 * 1000L,
        )

        val deleted = credentialFilesToDelete(names, listOf(saved), emptyList(), fileAges)

        assertEquals(setOf(eightDays), deleted)
    }
}
