package com.coder.agents.conversation

import com.coder.agents.chats.ChatCost
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OverviewDataTest {
    private fun body(name: String) =
        """{"attachments":[{"message_id":1,"part_index":0,"role":"user","file":{"type":"file","media_type":"text/plain","name":"$name","data":"ZGF0YQ=="}}]}"""

    @Test fun `loaded files are newest first and skip other roles`() {
        fun message(id: Long, role: String, vararg names: String) = ChatMessage(id, role, MessageContent(names.map {
            MessageBlock.Reference("file", it, ChatAttachment(it, "text/plain", null))
        }))
        val messages = listOf(message(1, "user", "a", "b"), message(2, "tool", "skipped"), message(3, "assistant", "c"))
        assertEquals(listOf("c", "b", "a"), loadedAttachments(messages).map { it.name })
    }

    @Test fun `earlier files follow the oldest loaded message`() = runBlocking {
        val asked = mutableListOf<Long>()
        val earlier = EarlierAttachments { asked += it; body("before-$it.txt") }
        earlier.load(9)
        earlier.load(9)
        assertEquals(listOf("before-9.txt"), earlier.files?.map { it.name })
        earlier.load(4)
        assertEquals(listOf("before-4.txt"), earlier.files?.map { it.name })
        earlier.load(null)
        assertNull(earlier.files)
        assertEquals(listOf(9L, 4L), asked)
    }

    @Test fun `a failure stays until a retry succeeds`() = runBlocking {
        var failing = true
        val earlier = EarlierAttachments { if (failing) throw IOException("down") else body("a.txt") }
        earlier.load(9)
        assertTrue(earlier.failed)
        assertFalse(earlier.loading)
        failing = false
        earlier.load(9)
        assertFalse(earlier.failed)
        assertEquals(1, earlier.files?.size)
    }

    @Test fun `a load cancelled with its screen starts again on the next visit`() = runBlocking {
        val answer = CompletableDeferred<String>()
        val earlier = EarlierAttachments { answer.await() }
        val visit = launch(start = CoroutineStart.UNDISPATCHED) { earlier.load(9) }
        assertTrue(earlier.loading)
        visit.cancel()
        visit.join()
        assertFalse(earlier.loading)
        answer.complete(body("a.txt"))
        earlier.load(9)
        assertEquals(1, earlier.files?.size)
    }

    @Test fun `the cost shows only on deployments that price chats`() = runBlocking {
        val hidden = OverviewCost({ false }) { error("not asked") }
        hidden.load("root", null)
        assertEquals(OverviewCostState.Hidden, hidden.state("root"))

        var offline = true
        val cost = OverviewCost({ if (offline) throw IOException("down") else true }) { ChatCost(2_000) }
        cost.load("root", null)
        assertEquals(OverviewCostState.Hidden, cost.state("root"))
        offline = false
        cost.load("root", null)
        assertEquals(OverviewCostState.Value(ChatCost(2_000)), cost.state("root"))
        assertEquals(OverviewCostState.Loading, cost.state("other"))
    }

    @Test fun `the cost reports a failure and a chat without a price`() = runBlocking {
        var answer: () -> ChatCost? = { throw IOException("down") }
        val cost = OverviewCost({ true }) { answer() }
        cost.load("root", Instant.EPOCH)
        assertEquals(OverviewCostState.Unavailable, cost.state("root"))
        answer = { null }
        cost.load("root", Instant.EPOCH)
        assertEquals(OverviewCostState.None, cost.state("root"))
    }
}
