package com.coder.agents.auth

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import com.coder.agents.ShareTargets
import com.coder.agents.alerts.BackgroundChecks
import com.coder.agents.alerts.NotificationKind
import com.coder.agents.alerts.backgroundMinutesKey
import com.coder.agents.alerts.completionSoundKey
import com.coder.agents.conversation.VoiceSettings
import com.coder.agents.conversation.collapsedKey
import com.coder.agents.git.styleKey
import com.coder.agents.logShareDirectory
import com.coder.agents.windowKey
import com.coder.agents.workspaceShareDirectory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal fun draftsKey(account: Account): String = "drafts:${account.preferenceKey}:${account.clientId}"

// Keep the settings that a later sign-in as the same user can use. Notification
// choices are listed explicitly so a new kind is not retained accidentally.
internal val accountSettings = setOf(
    appLockKey,
    keepChatsKey,
    configuredKey,
    NotificationKind.NeedsYou.key,
    NotificationKind.Failures.key,
    NotificationKind.Working.key,
    NotificationKind.Finishes.key,
    completionSoundKey,
    backgroundMinutesKey,
    themeKey,
    VoiceSettings.PAUSE,
    VoiceSettings.VOICE,
    VoiceSettings.SPEED,
    VoiceSettings.STEPS,
    styleKey,
    collapsedKey,
)

internal fun SharedPreferences.keepSettings() {
    edit {
        all.keys.filter { it !in accountSettings }.forEach(::remove)
    }
}

internal suspend fun forgetAccount(context: Context, store: CredentialStore, account: Account) {
    cleanupStep { SavedCopies.of(context, account).deleteAll() }
    cleanupStep { withContext(Dispatchers.IO) { RecentDeployments(context).add(account.host) } }
    cleanupStep { withContext(Dispatchers.Main.immediate) { BackgroundChecks(context, account).disable() } }
    cleanupStep { store.write(draftsKey(account), null) }
    cleanupStep { context.preferences(account).keepSettings() }
    cleanupStep { ShareTargets(context).forgetAccount(account.windowKey) }
    cleanupStep { withContext(Dispatchers.IO) { logShareDirectory(context).deleteRecursively() } }
    cleanupStep { withContext(Dispatchers.IO) { workspaceShareDirectory(context).deleteRecursively() } }
}

private suspend fun cleanupStep(step: suspend () -> Unit) {
    try {
        step()
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        // The account is ending even when one piece of local state cannot be removed.
    }
}
