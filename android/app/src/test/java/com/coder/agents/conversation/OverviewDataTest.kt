package com.coder.agents.conversation

import com.coder.agents.chats.ChatCost
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class OverviewDataTest {
    private fun body(messageId: Long, partIndex: Int = 0, name: String = "notes.txt") = JSONObject().put(
        "attachments", JSONArray().put(
            JSONObject().put("message_id", messageId).put("part_index", partIndex).put("role", "user").put(
                "file", JSONObject().put("type", "file").put("media_type", "text/plain").put("name", name)
                    .put("data", "ZGF0YQ=="),
            ),
        ),
    ).toString()

    @Test fun `a complete history clears the earlier list`() = runTest {
        val attachments = OverviewAttachments { body(1) }
        attachments.load(5, hasMore = true)
        assertEquals(listOf("1:0"), attachments.rows.orEmpty().map { it.key })
        attachments.load(5, hasMore = false)
        assertNull(attachments.rows)
        assertFalse(attachments.loading)
        assertFalse(attachments.failed)
    }

    @Test fun `a failure stays failed until the retry settles`() = runTest {
        var good = false
        val attachments = OverviewAttachments { if (good) body(1) else error("offline") }
        attachments.load(5, hasMore = true)
        assertNull(attachments.rows)
        assertTrue(attachments.failed)
        // A reload of the same boundary does not retry on its own.
        attachments.load(5, hasMore = true)
        assertTrue(attachments.failed)
        good = true
        attachments.retry()
        assertEquals(listOf("1:0"), attachments.rows.orEmpty().map { it.key })
        assertFalse(attachments.failed)
        assertFalse(attachments.retrying)
    }

    @Test fun `two chats keep independent attachment state`() = runTest {
        val first = OverviewAttachments { body(1, name = "first.txt") }
        val second = OverviewAttachments { body(2, name = "second.txt") }
        first.load(5, hasMore = true)
        assertNull(second.rows)
        second.load(5, hasMore = true)
        assertEquals("first.txt", first.rows.orEmpty().single().file.name)
        assertEquals("second.txt", second.rows.orEmpty().single().file.name)
    }

    @Test fun `the cost stays hidden without the entitlement`() = runTest {
        var fetches = 0
        val cost = OverviewCost(visibleFetch = { false }, fetch = { fetches++; ChatCost(1_000) })
        cost.load("root")
        assertEquals(false, cost.visible)
        assertNull(cost.cost)
        assertEquals(0, fetches)
    }

    @Test fun `a failed entitlement check hides the cost`() = runTest {
        var fetches = 0
        val cost = OverviewCost(visibleFetch = { error("offline") }, fetch = { fetches++; ChatCost(1_000) })
        cost.load("root")
        assertEquals(false, cost.visible)
        assertEquals(0, fetches)
    }

    @Test fun `a failed refresh keeps the last cost`() = runTest {
        var now = 0L
        var good = true
        val cost = OverviewCost(visibleFetch = { true }, fetch = { if (good) ChatCost(2_000) else error("offline") },
            now = { now })
        cost.load("root")
        assertEquals(2_000, cost.cost!!.totalCostMicros)
        // Within the stale window a reload is skipped.
        now = 10_000
        cost.load("root")
        assertFalse(cost.failed)
        // Past it, the failure keeps the loaded cost.
        now = 31_000
        good = false
        cost.load("root")
        assertTrue(cost.failed)
        assertEquals(2_000, cost.cost!!.totalCostMicros)
        assertFalse(cost.loading)
    }

    @Test fun `another chat root refetches immediately`() = runTest {
        var now = 0L
        val costs = mutableListOf<String>()
        val cost = OverviewCost(visibleFetch = { true }, fetch = { root -> costs.add(root); ChatCost(1) }, now = { now })
        cost.load("root")
        now = 1_000
        cost.load("other")
        assertEquals(listOf("root", "other"), costs)
    }
}
