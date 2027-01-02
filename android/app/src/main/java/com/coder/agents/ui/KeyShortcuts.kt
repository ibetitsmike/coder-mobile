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
    Projects(R.string.projects_title, KeyEvent.KEYCODE_2),
    Automations(R.string.automations_title, KeyEvent.KEYCODE_3),
    Workspaces(R.string.workspaces_title, KeyEvent.KEYCODE_4),
    Settings(R.string.settings_title, KeyEvent.KEYCODE_COMMA),
    Back(R.string.shortcut_back, KeyEvent.KEYCODE_LEFT_BRACKET),
    Escape(R.string.shortcut_escape, KeyEvent.KEYCODE_ESCAPE, 0),
    Panel(R.string.shortcut_panel, KeyEvent.KEYCODE_I, KeyEvent.META_CTRL_ON or KeyEvent.META_ALT_ON),
    Stop(R.string.shortcut_stop, KeyEvent.KEYCODE_PERIOD),
    ToggleList(R.string.shortcut_list, KeyEvent.KEYCODE_S, KeyEvent.META_CTRL_ON or KeyEvent.META_ALT_ON),
    NextChat(R.string.shortcut_next_chat, KeyEvent.KEYCODE_TAB),
    PreviousChat(R.string.shortcut_previous_chat, KeyEvent.KEYCODE_TAB, KeyEvent.META_CTRL_ON or KeyEvent.META_SHIFT_ON),
    Top(R.string.shortcut_top, KeyEvent.KEYCODE_DPAD_UP),
    Latest(R.string.shortcut_latest, KeyEvent.KEYCODE_DPAD_DOWN),
    PageDown(R.string.shortcut_page_down, KeyEvent.KEYCODE_SPACE, 0),
    PageUp(R.string.shortcut_page_up, KeyEvent.KEYCODE_SPACE, KeyEvent.META_SHIFT_ON);

    /** Compose moves the focus with Tab and the arrows, and the page of a preview takes every key, so these go first. */
    val goesFirst get() = this == NextChat || this == PreviousChat || this == Back || scrolls

    /** Without Ctrl. What has the focus, such as a text field, a button or a terminal, goes first. */
    val plain get() = modifiers and KeyEvent.META_CTRL_ON == 0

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

    /** Whether a text field has the focus. */
    var typing: () -> Boolean = { false }

    /** Whether the bar has Automations. The numbers are fixed, so without it that key does nothing. */
    var automations = true

    private val handlers = mutableListOf<(KeyShortcut) -> Boolean>()

    fun add(handler: (KeyShortcut) -> Boolean) { handlers += handler }
    fun remove(handler: (KeyShortcut) -> Boolean) { handlers -= handler }
    fun offers(shortcut: KeyShortcut) = shortcut != KeyShortcut.Automations || automations
    fun handle(shortcut: KeyShortcut) = offers(shortcut) && handlers.asReversed().any { it(shortcut) }

    /** What the system lists while the user holds the Meta key. */
    fun group(resources: Resources): KeyboardShortcutGroup? = if (handlers.isEmpty()) null else {
        KeyboardShortcutGroup(resources.getString(R.string.app_name), KeyShortcut.entries.filter(::offers).map {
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

/**
 * One step back on the right side of a wide window (DECISIONS P144), or null. [leave] leads to the page below and is null
 * without one. [smaller] ends full size and [closePanel] closes the panel, each null when there is nothing to do.
 */
internal fun stepBack(key: KeyShortcut, typing: Boolean, leave: (() -> Unit)?, chat: Boolean = false,
    smaller: (() -> Unit)? = null, closePanel: (() -> Unit)? = null): (() -> Unit)? = when (key) {
    KeyShortcut.Back -> smaller ?: leave
    // People press it in a chat to end typing or to close a menu.
    KeyShortcut.Escape -> if (typing) null else smaller ?: closePanel ?: leave.takeUnless { chat }
    else -> null
}

/** The keys of [stepBack] while the page that calls it shows. */
@Composable
internal fun BackKeys(leave: (() -> Unit)?, chat: Boolean = false, smaller: (() -> Unit)? = null, closePanel: (() -> Unit)? = null) {
    val keys = LocalShortcutHandlers.current
    KeyShortcuts { stepBack(it, keys.typing(), leave, chat, smaller, closePanel)?.invoke() != null }
}
