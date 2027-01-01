package com.coder.agents

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.HomeSection
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

internal sealed interface AppEntry

private const val internalEntry = "com.coder.agents.InternalEntry"

/** Opens the app at a place that only the app itself may name. Other apps cannot start this alias of MainActivity. */
internal fun Context.internalIntent(action: String) = Intent(action).setClassName(this, internalEntry)

internal class AlertRoute private constructor(val key: String) : AppEntry {
    companion object {
        const val prefix = "com.coder.agents.ALERT."
        private val format = Regex("[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}")

        fun from(action: String?): AlertRoute? {
            if (action == null || !action.startsWith(prefix)) return null
            return action.removePrefix(prefix).takeIf(format::matches)?.let(::AlertRoute)
        }
    }
}

/** A chat an assistant names. The app looks it up after the app lock. */
internal class NamedChat(val name: String) : AppEntry {
    companion object {
        private const val action = "com.coder.agents.OPEN_NAMED_CHAT"

        fun intent(context: Context, name: String): Intent =
            context.internalIntent(action).putExtra(Intent.EXTRA_TEXT, name)

        // The report of the chats shortens a long title and ends it with an ellipsis.
        fun from(action: String?, name: String?): NamedChat? =
            name?.trim()?.removeSuffix("…")?.trimEnd()?.takeIf { action == this.action && it.isNotEmpty() }?.let(::NamedChat)
    }
}

internal class HomeChat(
    val account: String,
    val chat: String,
) : AppEntry {
    companion object {
        fun from(shortcut: String?): HomeChat? = parseShortcutChat(shortcut)
    }
}

internal enum class Shortcut(val action: String) : AppEntry {
    NewChat("com.coder.agents.NEW_CHAT"),
    Voice("com.coder.agents.VOICE"),
    Workspaces("com.coder.agents.WORKSPACES");

    companion object {
        fun from(action: String?) = entries.firstOrNull { it.action == action }
    }
}

class ShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Shortcut.from(intent.action)?.let { target ->
            startActivity(internalIntent(target.action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }
        finish()
    }
}

internal class AppEntries(
    private val scope: CoroutineScope? = null,
) : ViewModel() {
    private var lookup: Job? = null

    var pending by mutableStateOf<AppEntry?>(null)
        private set
    var normalStart by mutableStateOf(true)
        private set

    fun receive(action: String?) {
        receive(Shortcut.from(action) ?: ChatRoute.from(action) ?: AlertRoute.from(action))
    }

    fun receive(entry: AppEntry?) {
        if (entry != null) {
            normalStart = false
            pending = entry
        }
    }

    fun dispatch(intent: Intent, find: suspend (String?) -> HomeChat?) {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        cancelLookup()
        if (intent.hasExtra(shortcutExtra)) {
            dispatch(intent.getStringExtra(shortcutExtra), find)
            return
        }
        val share = intent.sharedContent()
        if (share?.shortcut != null) {
            dispatch(share, find)
            return
        }
        dispatchWithoutShortcut(intent)
    }

    internal fun dispatch(shortcut: String?, find: suspend (String?) -> HomeChat?) = lookUp { find(shortcut) }

    /** Looked up at once, because another account can open before the share does. */
    internal fun dispatch(share: IncomingShare, find: suspend (String?) -> HomeChat?) = lookUp { share.into(find(share.shortcut)) }

    private fun lookUp(find: suspend () -> AppEntry?) {
        clear()
        lookup = (scope ?: viewModelScope).launch {
            val entry = find()
            if (isActive) receive(entry)
        }
    }

    internal fun dispatch(entry: AppEntry?) {
        cancelLookup()
        receive(entry)
    }

    private fun cancelLookup() {
        lookup?.cancel()
        lookup = null
    }

    private fun dispatchWithoutShortcut(intent: Intent) {
        if (intent.component?.className == internalEntry) {
            receive(intent.action)
            dispatch(NamedChat.from(intent.action, intent.getStringExtra(Intent.EXTRA_TEXT)))
            return
        }
        dispatch(intent.sharedContent())
        if (intent.action == Intent.ACTION_VIEW) dispatch(AppLink.from(intent.dataString))
    }

    fun open(selection: ChatSelection, resolved: String? = null) {
        when (val target = pending) {
            Shortcut.NewChat, Shortcut.Voice, is IncomingShare, is AppLink.NewChat -> if (resolved != null) selection.open(resolved) else {
                selection.section = HomeSection.Agents
                selection.creating = true
            }
            is AlertRoute, is ChatRoute -> resolved?.let(selection::open)
            is HomeChat -> selection.open(target.chat)
            is AppLink.Chat -> selection.open(target.id)
            is AppLink.Workspace -> {
                selection.workspaceId = target.id
                selection.section = HomeSection.Workspaces
            }
            AppLink.Agents -> selection.section = HomeSection.Agents
            is NamedChat -> if (resolved != null) selection.open(resolved) else selection.requestedSearch = target.name
            Shortcut.Workspaces -> selection.section = HomeSection.Workspaces
            null -> return
        }
        clear()
    }

    fun clear() {
        cancelLookup()
        pending = null
    }
}
