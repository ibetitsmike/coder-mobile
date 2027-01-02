package com.coder.agents.auth

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import com.coder.agents.ShareTargets
import com.coder.agents.alerts.BackgroundChecks
import com.coder.agents.alerts.NotificationKind
import com.coder.agents.alerts.backgroundMinutesKey
import com.coder.agents.alerts.completionSoundKey
import com.coder.agents.conversation.DraftStores
import com.coder.agents.conversation.VoiceSettings
import com.coder.agents.git.styleKey
import com.coder.agents.attachmentShareDirectory
import com.coder.agents.logShareDirectory
import com.coder.agents.windowKey
import com.coder.agents.workspaceShareDirectory
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl

internal fun draftsKey(account: Account): String = "drafts:${account.preferenceKey}:${account.clientId}"

// Keep the settings that a later sign-in as the same user can use.
internal val accountSettings = setOf(
    appLockKey,
    keepChatsKey,
    configuredKey,
    completionSoundKey,
    backgroundMinutesKey,
    themeKey,
    VoiceSettings.PAUSE,
    VoiceSettings.VOICE,
    VoiceSettings.SPEED,
    VoiceSettings.STEPS,
    styleKey,
) + NotificationKind.entries.map { it.key }

internal fun SharedPreferences.keepSettings() {
    edit {
        all.keys.filter { it !in accountSettings }.forEach(::remove)
    }
}

internal suspend fun forgetAccount(context: Context, account: Account) {
    cleanupStep { SavedCopies.of(context, account).deleteAll() }
    cleanupStep { withContext(Dispatchers.IO) { RecentDeployments(context).add(account.host) } }
    cleanupStep { withContext(Dispatchers.Main.immediate) { BackgroundChecks(context, account).disable() } }
    cleanupStep { DraftStores.get(context).end(draftsKey(account)) }
    cleanupStep { context.preferences(account).keepSettings() }
    cleanupStep { ShareTargets(context).forgetAccount(account.windowKey) }
    cleanupStep { withContext(Dispatchers.IO) { logShareDirectory(context, account.origin).deleteRecursively() } }
    cleanupStep { withContext(Dispatchers.IO) { attachmentShareDirectory(context, account.origin).deleteRecursively() } }
    cleanupStep { withContext(Dispatchers.IO) { workspaceShareDirectory(context, account.origin).deleteRecursively() } }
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

private val accountFileName = Regex("""[0-9a-f]{64}""")
private val credentialFileNamePattern = Regex("""^([0-9a-f]{64})(?:\.(?:new|bak))?$""")
private const val credentialFileRetentionMillis = 7L * 24 * 60 * 60 * 1000

/** Hashed credential files that no saved or recent account needs and are old enough to remove. */
internal fun credentialFilesToDelete(
    fileNames: Collection<String>,
    accounts: List<Account>,
    recentOrigins: List<HttpUrl>,
    fileAges: Map<String, Long>,
): Set<String> {
    val kept = mutableSetOf(credentialFileName(sessionKey))
    accounts.forEach { account ->
        kept += credentialFileName(draftsKey(account))
        kept += credentialFileName(registrationKey(account.origin))
    }
    recentOrigins.forEach { origin -> kept += credentialFileName(registrationKey(origin)) }
    return fileNames.filterTo(mutableSetOf()) { name ->
        val match = credentialFileNamePattern.matchEntire(name) ?: return@filterTo false
        match.groupValues[1] !in kept && fileAges.getValue(name) >= credentialFileRetentionMillis
    }
}

internal suspend fun cleanupOldAccountFiles(
    context: Context,
    accounts: Deployments?,
    recentOrigins: List<HttpUrl>,
) {
    if (accounts == null) return
    withContext(Dispatchers.IO) {
        val saved = accounts.accounts
        val savedPreferences = saved.mapTo(mutableSetOf(), ::preferenceFileName)
        File(context.applicationInfo.dataDir, "shared_prefs").listFiles().orEmpty().forEach { file ->
            if (!file.isFile) return@forEach
            // SharedPreferences stores its logical name with an .xml suffix.
            val name = file.name.removeSuffix(".xml")
            if (accountFileName.matches(name) && name !in savedPreferences) {
                val _ = runCatching { context.getSharedPreferences(name, Context.MODE_PRIVATE).keepSettings() }
            }
        }

        val directory = context.noBackupFilesDir
        val files = directory.listFiles().orEmpty()
        val now = System.currentTimeMillis()
        val fileAges = files.associate { it.name to now - it.lastModified() }
        val remove = credentialFilesToDelete(files.map { it.name }, saved, recentOrigins, fileAges)
        files.filter { it.isFile && it.name in remove }.forEach { val _ = runCatching { it.delete() } }
    }
}
