package com.coder.agents

import org.junit.Assert.*
import org.junit.Test

class SignInModelTest {
    @Test fun `automations require the experiment and a feed`() {
        assertFalse(automationsOffered(null, true))
        assertFalse(automationsOffered(emptySet(), true))
        assertFalse(automationsOffered(setOf("chat-automations"), false))
        assertTrue(automationsOffered(setOf("chat-automations"), true))
    }
}
