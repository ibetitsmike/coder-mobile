package com.coder.agents

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import androidx.core.net.toUri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private const val prefix = "chat:"
private const val category = "com.coder.agents.SHARE_CHAT"
private const val keptTargets = 4

/**
 * The chats the share sheet offers beside the apps: those the user opened last on the open
 * deployment. A shortcut is what Android calls such a suggestion.
 */
internal class ShareTargets(private val context: Context) {
    private val manager = context.getSystemService(ShortcutManager::class.java)
    private val all get() = manager.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC or ShortcutManager.FLAG_MATCH_CACHED)
        .filter { it.id.startsWith(prefix) }

    /** `account` is a [windowKey], which names no deployment. */
    suspend fun offer(account: String, chat: String, title: String) = quietly {
        manager.pushDynamicShortcut(ShortcutInfo.Builder(context, id(account, chat))
            .setShortLabel(title.ifBlank { context.getString(R.string.app_name) })
            .setIcon(Icon.createWithResource(context, R.drawable.shortcut_chat))
            .setIntent(Intent(Intent.ACTION_VIEW, "${AppLink.PREFIX}chat/$chat".toUri(), context, MainActivity::class.java))
            .setCategories(setOf(category)).setLongLived(true)
            // The launcher's menu keeps its own entries.
            .setExcludedFromSurfaces(ShortcutInfo.SURFACE_LAUNCHER).build())
        // At its limit Android would drop a shortcut by rank, which can be another one of the app's.
        remove(all.sortedByDescending { it.lastChangedTimestamp }.drop(keptTargets))
    }

    suspend fun forget(account: String, chat: String) = quietly { remove(all.filter { it.id == id(account, chat) }) }

    /** Titles stay only while their deployment is open and the app has no lock. */
    suspend fun keepOnly(account: String?) = quietly { remove(all.filter { account == null || !it.id.startsWith("$prefix$account:") }) }

    /** The chat of a shortcut that this app offered. Any app can put an ID in a share. */
    suspend fun chat(account: String, shortcut: String): String? {
        val known = withContext(Dispatchers.IO) { runCatching { all.any { it.id == shortcut } }.getOrDefault(false) }
        return shortcut.takeIf { known && it.startsWith("$prefix$account:") }?.removePrefix("$prefix$account:")
    }

    private fun id(account: String, chat: String) = "$prefix$account:$chat"

    private fun remove(shortcuts: List<ShortcutInfo>) {
        if (shortcuts.isNotEmpty()) manager.removeLongLivedShortcuts(shortcuts.map { it.id })
    }

    // The launcher service can refuse calls, and suggestions are not worth an error.
    private suspend fun quietly(block: () -> Unit) { withContext(Dispatchers.IO) { runCatching(block) } }
}
