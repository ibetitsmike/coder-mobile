package com.coder.agents.ui

import android.content.res.Resources
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.staticCompositionLocalOf
import com.coder.agents.R

/** The app's keyboard shortcuts, in the order the system's shortcut list shows them. */
internal enum class KeyShortcut(val label: Int, val key: Int, val modifiers: Int = KeyEvent.META_CTRL_ON) {
    Search(R.string.jump_title, KeyEvent.KEYCODE_K),
    Find(R.string.shortcut_find, KeyEvent.KEYCODE_F),
    NewChat(R.string.new_chat, KeyEvent.KEYCODE_N),
    Agents(R.string.home_agents, KeyEvent.KEYCODE_1),
    Workspaces(R.string.workspaces_title, KeyEvent.KEYCODE_2),
    Settings(R.string.settings_title, KeyEvent.KEYCODE_3),
    OpenSettings(R.string.shortcut_settings, KeyEvent.KEYCODE_COMMA),
    Panel(R.string.shortcut_panel, KeyEvent.KEYCODE_I, KeyEvent.META_CTRL_ON or KeyEvent.META_ALT_ON),
    Stop(R.string.shortcut_stop, KeyEvent.KEYCODE_PERIOD),
    ToggleList(R.string.shortcut_list, KeyEvent.KEYCODE_S, KeyEvent.META_CTRL_ON or KeyEvent.META_ALT_ON),
    NextChat(R.string.shortcut_next_chat, KeyEvent.KEYCODE_TAB),
    PreviousChat(R.string.shortcut_previous_chat, KeyEvent.KEYCODE_TAB, KeyEvent.META_CTRL_ON or KeyEvent.META_SHIFT_ON),
    Top(R.string.shortcut_top, KeyEvent.KEYCODE_DPAD_UP),
    Latest(R.string.shortcut_latest, KeyEvent.KEYCODE_DPAD_DOWN);

    /** Compose moves the focus with Tab and the arrows, so these go first. */
    val movesFocus get() = this == NextChat || this == PreviousChat || scrolls

    /** In a text field the arrows are the editor's. */
    val scrolls get() = this == Top || this == Latest

    companion object {
        /** A terminal needs the Ctrl keys for its shell, so every shortcut also works with Shift. */
        fun of(key: Int, meta: Int): KeyShortcut? {
            fun find(mask: Int) = entries.firstOrNull { it.key == key && it.modifiers == meta and mask }
            return find(modifierKeys or KeyEvent.META_SHIFT_ON) ?: find(modifierKeys)
        }

        private const val modifierKeys = KeyEvent.META_CTRL_ON or KeyEvent.META_ALT_ON or KeyEvent.META_META_ON
    }
}

/** Who handles the shortcuts now. The one added last goes first, as with Back. */
internal class ShortcutHandlers {
    /** A terminal gets every key without Shift. */
    var inTerminal = false

    /** Runs for an Escape that nothing with focus used. */
    var onEscape: (() -> Unit)? = null

    private val handlers = mutableListOf<(KeyShortcut) -> Boolean>()

    fun add(handler: (KeyShortcut) -> Boolean) { handlers += handler }
    fun remove(handler: (KeyShortcut) -> Boolean) { handlers -= handler }
    fun handle(shortcut: KeyShortcut) = handlers.asReversed().any { it(shortcut) }

    /** What the system lists while the user holds the Meta key. */
    fun group(resources: Resources): KeyboardShortcutGroup? = if (handlers.isEmpty()) null else {
        KeyboardShortcutGroup(resources.getString(R.string.app_name), KeyShortcut.entries.map {
            KeyboardShortcutInfo(resources.getString(it.label), it.key, it.modifiers)
        })
    }
}

internal val LocalShortcutHandlers = staticCompositionLocalOf { ShortcutHandlers() }

/** Handles shortcuts while it is composed. [handle] returns false for one it leaves to the screen around it. */
@Composable
internal fun KeyShortcuts(handle: (KeyShortcut) -> Boolean) {
    val handlers = LocalShortcutHandlers.current
    val current by rememberUpdatedState(handle)
    DisposableEffect(handlers) {
        val handler = { shortcut: KeyShortcut -> current(shortcut) }
        handlers.add(handler)
        onDispose { handlers.remove(handler) }
    }
}
