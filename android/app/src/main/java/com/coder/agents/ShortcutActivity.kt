package com.coder.agents

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import com.coder.agents.ui.ChatSelection
import com.coder.agents.ui.HomeSection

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

    fun receive(action: String?) {
        (Shortcut.from(action) ?: ChatRoute.from(action) ?: AlertRoute.from(action))?.let { pending = it }
    }

    fun dispatch(intent: Intent) {
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        receive(intent.action)
        intent.sharedContent()?.let { pending = it }
    }

    fun open(selection: ChatSelection, resolved: String? = null) {
        when (pending) {
            Shortcut.NewChat, Shortcut.Voice, is IncomingShare -> {
                selection.section = HomeSection.Agents
                selection.creating = true
            }
            is AlertRoute, is ChatRoute -> resolved?.let(selection::open)
            Shortcut.Workspaces -> selection.section = HomeSection.Workspaces
            null -> return
        }
        clear()
    }

    fun clear() { pending = null }
}
