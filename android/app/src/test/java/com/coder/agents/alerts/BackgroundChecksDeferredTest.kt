package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class BackgroundChecksDeferredTest {
    @Test fun `failed and excess finished chats are deferred`() {
        val chats = (1..5).map { index ->
            ChatSummary("chat$index", "Build", ChatStatus.Waiting, Instant.EPOCH, ownerId = "me")
        }
        assertEquals(setOf("chat2", "chat4", "chat5"), deferredChatIds(chats, setOf("chat2")))
        assertEquals(setOf("chat4", "chat5"), deferredChatIds(chats, emptySet()))
    }
}
