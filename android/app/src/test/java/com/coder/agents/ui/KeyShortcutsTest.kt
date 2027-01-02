package com.coder.agents.ui

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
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

    @Test fun `Shift tells the previous chat from the next one`() {
        assertEquals(KeyShortcut.NextChat, KeyShortcut.of(KeyEvent.KEYCODE_TAB, ctrl))
        assertEquals(KeyShortcut.PreviousChat, KeyShortcut.of(KeyEvent.KEYCODE_TAB, ctrl or shift))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_TAB, 0))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_TAB, shift))
        assertEquals(KeyShortcut.Top, KeyShortcut.of(KeyEvent.KEYCODE_DPAD_UP, ctrl or shift))
    }

    @Test fun `the next chat wraps around and starts at an end without an open one`() {
        val chats = listOf("a", "b", "c")
        assertEquals("b", chats.neighbor("a", next = true))
        assertEquals("a", chats.neighbor("c", next = true))
        assertEquals("c", chats.neighbor("a", next = false))
        assertEquals("a", chats.neighbor(null, next = true))
        assertEquals("c", chats.neighbor("gone", next = false))
        assertNull(emptyList<String>().neighbor("a", next = true))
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

    @Test fun `the numbers follow the bar and Settings has only the comma`() {
        val numbers = listOf(KeyEvent.KEYCODE_1, KeyEvent.KEYCODE_2, KeyEvent.KEYCODE_3, KeyEvent.KEYCODE_4).map { KeyShortcut.of(it, ctrl) }
        assertEquals(listOf(KeyShortcut.Agents, KeyShortcut.Projects, KeyShortcut.Automations, KeyShortcut.Workspaces), numbers)
        assertEquals(HomeTab.entries.map { it.label }, numbers.map { it!!.label })
        assertEquals(listOf(KeyEvent.KEYCODE_COMMA), KeyShortcut.entries.filter { it.name == "Settings" }.map { it.key })
    }

    @Test fun `without automations 3 does nothing and 4 stays Workspaces`() {
        val handlers = ShortcutHandlers()
        val calls = mutableListOf<KeyShortcut>()
        handlers.add { calls += it; true }
        handlers.automations = false
        assertFalse(handlers.handle(KeyShortcut.Automations))
        assertTrue(handlers.handle(KeyShortcut.Workspaces))
        assertEquals(listOf(KeyShortcut.Workspaces), calls)
        assertFalse(handlers.offers(KeyShortcut.Automations))
        handlers.automations = true
        assertTrue(handlers.handle(KeyShortcut.Automations))
    }

    @Test fun `a terminal keeps Escape and Space with Shift and gives the app Ctrl-Shift-bracket`() {
        assertEquals(KeyShortcut.Back, KeyShortcut.of(KeyEvent.KEYCODE_LEFT_BRACKET, ctrl))
        assertEquals(KeyShortcut.Back, KeyShortcut.of(KeyEvent.KEYCODE_LEFT_BRACKET, ctrl or shift))
        assertEquals(KeyShortcut.PageDown, KeyShortcut.of(KeyEvent.KEYCODE_SPACE, 0))
        assertEquals(KeyShortcut.PageUp, KeyShortcut.of(KeyEvent.KEYCODE_SPACE, shift))
        assertNull(KeyShortcut.of(KeyEvent.KEYCODE_SPACE, ctrl))
        assertEquals(listOf(KeyShortcut.Escape, KeyShortcut.PageDown, KeyShortcut.PageUp), KeyShortcut.entries.filter { it.plain })
    }

    @Test fun `Escape takes one step at a time and never leaves a chat`() {
        val leave = {}
        val smaller = {}
        val close = {}
        val escape = KeyShortcut.Escape
        assertNull(stepBack(escape, typing = true, leave, smaller = smaller, closePanel = close))
        assertSame(smaller, stepBack(escape, typing = false, leave, chat = true, smaller, close))
        assertSame(close, stepBack(escape, typing = false, leave, chat = true, closePanel = close))
        assertNull(stepBack(escape, typing = false, leave, chat = true))
        assertSame(leave, stepBack(escape, typing = false, leave))
        assertNull(stepBack(escape, typing = false, leave = null))
    }

    @Test fun `Ctrl-bracket ends full size, then leaves the page, and lets the panel be`() {
        val leave = {}
        val smaller = {}
        val close = {}
        assertSame(smaller, stepBack(KeyShortcut.Back, typing = true, leave, chat = true, smaller, close))
        assertSame(leave, stepBack(KeyShortcut.Back, typing = true, leave, chat = true, closePanel = close))
        assertNull(stepBack(KeyShortcut.Back, typing = false, leave = null, chat = true, closePanel = close))
        assertNull(stepBack(KeyShortcut.Stop, typing = false, leave, smaller = smaller, closePanel = close))
    }
}
