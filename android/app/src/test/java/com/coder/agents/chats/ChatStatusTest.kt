package com.coder.agents.chats

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class ChatStatusTest {
    private val known = listOf(ChatStatus.RequiresAction, ChatStatus.Error, ChatStatus.Running, ChatStatus.Interrupting,
        ChatStatus.Waiting, ChatStatus.Paused)

    @Test fun `every status reads back from its own text and an unknown one keeps it`() {
        for (status in known) assertSame(status, ChatStatus.of(status.wire))
        assertEquals("future", ChatStatus.of("future").wire)
        assertEquals(ChatStatus.Unknown("future"), ChatStatus.of("future"))
    }

    @Test fun `an interrupted turn still works and an unknown status claims nothing`() {
        val all = known + ChatStatus.Unknown("future")
        assertEquals(listOf(ChatStatus.Running, ChatStatus.Interrupting), all.filter { it.working })
        assertEquals(listOf(ChatStatus.RequiresAction, ChatStatus.Running, ChatStatus.Interrupting), all.filter { it.active })
        assertEquals(listOf(ChatStatus.Waiting, ChatStatus.Paused), all.filter { it.finished })
    }
}
