package com.coder.agents.alerts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class WaitingFlagsTest {
    @Test fun `only changed flags are returned and true does not repeat`() {
        val flags = WaitingFlags()
        assertEquals(mapOf("chat" to true), flags.update(mapOf("chat" to true)) { it == "chat" })
        assertTrue(flags.update(mapOf("chat" to true)) { it == "chat" }.isEmpty())
        assertTrue(WaitingFlags().update(mapOf("chat" to false)) { true }.isEmpty())
        assertEquals(mapOf("chat" to false), flags.update(mapOf("chat" to false)) { it == "chat" })
        assertEquals(mapOf("chat" to true), flags.update(mapOf("chat" to true)) { it == "chat" })
    }

    @Test fun `unknown chats are not remembered`() {
        val flags = WaitingFlags()
        assertTrue(flags.update(mapOf("unknown" to true)) { false }.isEmpty())
        assertEquals(mapOf("unknown" to true), flags.update(mapOf("unknown" to true)) { true })
    }

    @Test fun `the flag memory keeps one thousand chats`() {
        val flags = WaitingFlags()
        for (index in 0..1_000) flags.update(mapOf("chat$index" to true)) { true }
        assertTrue(flags.update(mapOf("chat1000" to true)) { true }.isEmpty())
        assertEquals(mapOf("chat0" to true), flags.update(mapOf("chat0" to true)) { true })
    }
}
