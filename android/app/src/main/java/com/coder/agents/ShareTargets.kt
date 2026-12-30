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
// New chat and Workspaces from shortcuts.xml, and Needs you.
private const val otherShortcuts = 3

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
        val id = id(account, chat)
        // At its limit Android would drop a shortcut by rank, which can be another one of the app's.
        val kept = minOf(keptTargets, manager.maxShortcutCountPerActivity - otherShortcuts).coerceAtLeast(1)
        remove(all.filter { it.id != id }.sortedWith(compareBy({ !it.isDynamic }, { it.rank })).drop(kept - 1))
        manager.pushDynamicShortcut(ShortcutInfo.Builder(context, id)
            .setShortLabel(title.ifBlank { context.getString(R.string.app_name) })
            .setIcon(Icon.createWithResource(context, R.drawable.shortcut_chat))
            .setIntent(Intent(Intent.ACTION_VIEW, "${AppLink.PREFIX}chat/$chat".toUri(), context, MainActivity::class.java))
            .setCategories(setOf(category)).setLongLived(true)
            // The latest chat first, but behind "Needs you" in the launcher's menu.
            .setRank(if (manager.dynamicShortcuts.any { it.id == needsYouId }) 1 else 0).build())
    }

    suspend fun forget(account: String, chat: String) = quietly { withdraw { it == id(account, chat) } }

    /** Titles stay only while their deployment is open and the app has no lock. */
    suspend fun keepOnly(account: String?) = quietly { withdraw { account == null || !it.startsWith("$prefix$account:") } }

    suspend fun forgetAccount(windowKey: String) = quietly { withdraw { it.startsWith("$prefix$windowKey:") } }

    /** The chat of a shortcut that this app offered. Any app can put an ID in a share. */
    suspend fun chat(account: String, shortcut: String): String? {
        val known = withContext(Dispatchers.IO) { runCatching { all.any { it.id == shortcut } }.getOrDefault(false) }
        return shortcut.takeIf { known && it.startsWith("$prefix$account:") }?.removePrefix("$prefix$account:")
    }

    private fun id(account: String, chat: String) = "$prefix$account:$chat"

    private fun withdraw(matches: (String) -> Boolean) {
        remove(all.filter { matches(it.id) })
        // Only the user can take a shortcut off the Home Screen, but its title can go.
        val name = context.getString(R.string.app_name)
        val pinned = manager.pinnedShortcuts.filter { it.id.startsWith(prefix) && matches(it.id) && it.shortLabel != name }
        if (pinned.isNotEmpty()) manager.updateShortcuts(pinned.map { ShortcutInfo.Builder(context, it.id).setShortLabel(name).build() })
    }

    private fun remove(shortcuts: List<ShortcutInfo>) {
        if (shortcuts.isNotEmpty()) manager.removeLongLivedShortcuts(shortcuts.map { it.id })
    }

    // The launcher service can refuse calls, and suggestions are not worth an error.
    private suspend fun quietly(block: () -> Unit) { withContext(Dispatchers.IO) { runCatching(block) } }
}
