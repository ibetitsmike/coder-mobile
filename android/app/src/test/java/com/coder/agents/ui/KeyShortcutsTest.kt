package com.coder.agents.ui

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyShortcutsTest {
    private val ctrl = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON
    private val shift = KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON
    private val alt = KeyEvent.META_ALT_ON or KeyEvent.META_ALT_LEFT_ON

    @Test fun `a shortcut needs exactly its keys and Shift changes nothing`() {
        assertEquals(KeyShortcut.Search, KeyShortcut.of(KeyEvent.KEYCODE_K, ctrl))
        assertEquals(KeyShortcut.Search, KeyShortcut.of(KeyEvent.KEYCODE_K, ctrl or shift or KeyEvent.META_CAPS_LOCK_ON))
        assertEquals(KeyShortcut.Panel, KeyShortcut.of(KeyEvent.KEYCODE_I, ctrl or alt))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_K, 0))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_K, shift))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_K, ctrl or alt))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_I, ctrl))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_N, ctrl or KeyEvent.META_META_ON))
    }

    @Test fun `no two shortcuts share their keys`() {
        assertEquals(KeyShortcut.entries.size, KeyShortcut.entries.distinctBy { it.key to it.modifiers }.size)
    }

    @Test fun `the last screen added goes first and can leave a shortcut to the one around it`() {
        val handlers = ShortcutHandlers()
        val calls = mutableListOf<String>()
        val inner = { shortcut: KeyShortcut -> calls += "inner"; shortcut == KeyShortcut.Find }
        handlers.add { calls += "outer"; it != KeyShortcut.Stop }
        handlers.add(inner)
        assertTrue(handlers.handle(KeyShortcut.Find))
        assertEquals(listOf("inner"), calls)
        assertTrue(handlers.handle(KeyShortcut.Search))
        assertEquals(listOf("inner", "inner", "outer"), calls)
        assertFalse(handlers.handle(KeyShortcut.Stop))
        handlers.remove(inner)
        calls.clear()
        assertTrue(handlers.handle(KeyShortcut.Find))
        assertEquals(listOf("outer"), calls)
    }
}
