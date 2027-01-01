package com.coder.agents

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import androidx.core.net.toUri
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private const val prefix = "chat:"
private const val category = "com.coder.agents.SHARE_CHAT"
private const val keptTargets = 4
// New chat and Workspaces from shortcuts.xml, and Needs you.
private const val otherShortcuts = 3
internal const val shortcutExtra = "com.coder.agents.SHORTCUT_ID"

internal fun parseShortcutChat(id: String?): HomeChat? {
    if (id == null || !id.startsWith(prefix)) return null
    val target = id.removePrefix(prefix)
    val separator = target.indexOf(':')
    if (separator <= 0 || separator == target.lastIndex) return null
    return HomeChat(target.substring(0, separator), target.substring(separator + 1))
}

internal fun shortcutIdsToEnable(
    pinned: List<Pair<String, Boolean>>,
    accounts: Set<String>,
): List<String> = pinned.filter { (id, enabled) ->
    val target = parseShortcutChat(id)
    !enabled && target != null && target.account in accounts
}.map { it.first }

/**
 * The chats the share sheet offers beside the apps: those the user opened last on the open
 * deployment. A shortcut is what Android calls such a suggestion.
 */
internal class ShareTargets(private val context: Context) {
    private companion object {
        // An open share sheet still shows them. Nothing of an ended account may stay on disk for that.
        val withdrawn: MutableSet<String> = ConcurrentHashMap.newKeySet()
    }

    private val manager = context.getSystemService(ShortcutManager::class.java)
    private val all get() = manager.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC or ShortcutManager.FLAG_MATCH_CACHED)
        .filter { it.id.startsWith(prefix) }
    private val pinned get() = manager.pinnedShortcuts.filter { it.id.startsWith(prefix) }

    /** `account` is a [windowKey], which names no deployment. */
    suspend fun offer(account: String, chat: String, title: String) = quietly {
        val id = id(account, chat)
        // At its limit Android would drop a shortcut by rank, which can be another one of the app's.
        val kept = minOf(keptTargets, manager.maxShortcutCountPerActivity - otherShortcuts).coerceAtLeast(1)
        remove(all.filter { it.id != id }.sortedWith(compareBy({ !it.isDynamic }, { it.rank })).drop(kept - 1))
        manager.pushDynamicShortcut(ShortcutInfo.Builder(context, id)
            .setShortLabel(title.ifBlank { context.getString(R.string.app_name) })
            .setIcon(Icon.createWithResource(context, R.drawable.shortcut_chat))
            .setIntent(chatIntent(id, chat))
            .setCategories(setOf(category)).setLongLived(true)
            // The latest chat first, but behind "Needs you" in the launcher's menu.
            .setRank(if (manager.dynamicShortcuts.any { it.id == needsYouId }) 1 else 0).build())
    }

    suspend fun forget(account: String, chat: String) = quietly { withdraw { it == id(account, chat) } }

    /** Titles stay only while their deployment is open and the app has no lock. */
    suspend fun keepOnly(account: String?) = quietly {
        withdraw { account == null || !it.startsWith("$prefix$account:") }
        val pinned = pinned
        val updates = pinned.mapNotNull { shortcut ->
            val target = parseShortcutChat(shortcut.id) ?: return@mapNotNull null
            if (shortcut.intent?.getStringExtra(shortcutExtra) != null) return@mapNotNull null
            ShortcutInfo.Builder(context, shortcut.id)
                .setIntent(chatIntent(shortcut.id, target.chat)).build()
        }
        if (updates.isNotEmpty()) manager.updateShortcuts(updates)
    }

    suspend fun enable(accounts: Set<String>) = quietly {
        val ids = shortcutIdsToEnable(pinned.map { it.id to it.isEnabled }, accounts)
        if (ids.isNotEmpty()) manager.enableShortcuts(ids)
    }

    suspend fun forgetAccount(windowKey: String) = quietly {
        withdraw { it.startsWith("$prefix$windowKey:") }
        val ids = pinned.filter { parseShortcutChat(it.id)?.account == windowKey }.map { it.id }
        if (ids.isNotEmpty()) {
            manager.disableShortcuts(ids, context.getString(R.string.chat_deployment_not_signed_in))
        }
    }

    /** The chat of a shortcut that this app offered. Any app can put an ID in an intent. */
    suspend fun destination(shortcut: String?): HomeChat? {
        val id = shortcut ?: return null
        val target = parseShortcutChat(id) ?: return null
        val known = withContext(Dispatchers.IO) {
            runCatching { id in withdrawn || (all + pinned).any { it.id == id } }.getOrDefault(false)
        }
        return if (known) target else null
    }

    private fun id(account: String, chat: String) = "$prefix$account:$chat"

    private fun chatIntent(id: String, chat: String) =
        Intent(Intent.ACTION_VIEW, "${AppLink.PREFIX}chat/$chat".toUri(), context, MainActivity::class.java)
            .putExtra(shortcutExtra, id)

    private fun withdraw(matches: (String) -> Boolean) {
        remove(all.filter { matches(it.id) })
        // Only the user can take a shortcut off the Home Screen, but its title can go.
        val name = context.getString(R.string.app_name)
        val matching = pinned.filter { matches(it.id) && it.shortLabel != name }
        if (matching.isNotEmpty()) manager.updateShortcuts(matching.map {
            ShortcutInfo.Builder(context, it.id).setShortLabel(name).build()
        })
    }

    private fun remove(shortcuts: List<ShortcutInfo>) {
        if (shortcuts.isEmpty()) return
        val ids = shortcuts.map { it.id }
        withdrawn += ids
        manager.removeLongLivedShortcuts(ids)
    }

    // The launcher service can refuse calls, and suggestions are not worth an error.
    private suspend fun quietly(block: () -> Unit) { withContext(Dispatchers.IO) { runCatching(block) } }
}
