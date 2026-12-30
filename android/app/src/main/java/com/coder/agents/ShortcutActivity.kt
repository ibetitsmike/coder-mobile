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
import kotlinx.coroutines.launch

internal sealed interface AppEntry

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
            Intent(context, MainActivity::class.java).setAction(action).putExtra(Intent.EXTRA_TEXT, name)

        fun from(action: String?, name: String?): NamedChat? =
            name?.trim()?.takeIf { action == this.action && it.isNotEmpty() }?.let(::NamedChat)
    }
}

internal class HomeChat private constructor(
    val shortcut: String,
    val account: String,
    val chat: String,
) : AppEntry {
    companion object {
        fun from(shortcut: String?): HomeChat? {
            val id = shortcut ?: return null
            val target = parseShortcutChat(id) ?: return null
            return HomeChat(id, target.account, target.chat)
        }
    }

    fun forAccount(account: String): HomeChat? = takeIf { this.account == account }
}

internal fun homeChatFrom(shortcut: String?, known: (String) -> Boolean): HomeChat? =
    HomeChat.from(shortcut)?.takeIf { known(it.shortcut) }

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
            startActivity(Intent(this, MainActivity::class.java).setAction(target.action)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }
        finish()
    }
}

internal class AppEntries : ViewModel() {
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

    fun dispatch(intent: Intent) = dispatch(intent) { false }

    fun dispatch(intent: Intent, known: (String) -> Boolean) {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (intent.hasExtra(shortcutExtra)) {
            receive(homeChatFrom(intent.getStringExtra(shortcutExtra), known))
            return
        }
        dispatchWithoutShortcut(intent)
    }

    fun dispatch(intent: Intent, context: Context) {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (intent.hasExtra(shortcutExtra)) {
            val shortcut = intent.getStringExtra(shortcutExtra)
            clear()
            viewModelScope.launch {
                val target = ShareTargets(context.applicationContext).destination(shortcut)
                if (target != null) receive(target)
            }
            return
        }
        dispatchWithoutShortcut(intent)
    }

    private fun dispatchWithoutShortcut(intent: Intent) {
        receive(intent.action)
        receive(intent.sharedContent())
        if (intent.action == Intent.ACTION_VIEW) receive(AppLink.from(intent.dataString))
        receive(NamedChat.from(intent.action, intent.getStringExtra(Intent.EXTRA_TEXT)))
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

    fun clear() { pending = null }
}
