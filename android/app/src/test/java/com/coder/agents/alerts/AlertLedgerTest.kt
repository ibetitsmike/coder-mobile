package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.time.Instant
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertLedgerTest {
    private fun chat(id: String = "chat", status: ChatStatus, seconds: Long) =
        ChatSummary(id, "Build", status, Instant.ofEpochSecond(seconds), ownerId = "me")

    private fun workspace(id: String = "ws", buildId: String = "build", status: BuildStatus = BuildStatus.Starting) =
        Workspace(id, "dev", "owner", "demo", "t", "Linux", WorkspaceBuild(buildId, status, "start", "v", BuildStatus.Running))

    @Test fun `first snapshots are quiet baselines even when full of alerts or empty`() {
        val ledger = AlertLedger()
        val rows = listOf(chat(status = ChatStatus.RequiresAction, seconds = 1), chat(id = "broken", status = ChatStatus.Error, seconds = 1),
            chat(id = "busy", status = ChatStatus.Running, seconds = 1))
        assertTrue(ledger.chats(rows).isEmpty())
        assertTrue(ledger.chats(rows).isEmpty())
        assertTrue(ledger.builds(listOf(workspace(status = BuildStatus.Failed))).isEmpty())

        val empty = AlertLedger()
        assertTrue(empty.chats(emptyList()).isEmpty())
        assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1) to NotificationKind.NeedsYou),
            empty.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1))))
    }

    @Test fun `later snapshots announce needs you failures and finished turns`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1) to NotificationKind.NeedsYou),
            ledger.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1))))
        assertTrue(ledger.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 2))).isEmpty())
        assertTrue(ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 3))).isEmpty())
        assertEquals(listOf(chat(status = ChatStatus.Waiting, seconds = 4) to NotificationKind.Finishes),
            ledger.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 4))))
        assertEquals(listOf(chat(status = ChatStatus.Error, seconds = 5) to NotificationKind.Failures),
            ledger.chats(listOf(chat(status = ChatStatus.Error, seconds = 5))))
        assertTrue(ledger.chats(listOf(chat(status = ChatStatus.Error, seconds = 6))).isEmpty())

        val interrupts = AlertLedger()
        interrupts.chats(listOf(chat(id = "h", status = ChatStatus.Interrupting, seconds = 0)))
        assertTrue(interrupts.chats(listOf(chat(id = "h", status = ChatStatus.Waiting, seconds = 1))).isEmpty())

        val pausing = AlertLedger()
        pausing.chats(listOf(chat(id = "p", status = ChatStatus.Running, seconds = 0)))
        assertEquals(listOf(chat(id = "p", status = ChatStatus.Paused, seconds = 1) to NotificationKind.Finishes),
            pausing.chats(listOf(chat(id = "p", status = ChatStatus.Paused, seconds = 1))))

        val appearing = AlertLedger()
        appearing.chats(listOf(chat(id = "a", status = ChatStatus.Waiting, seconds = 0)))
        assertEquals(listOf(chat(id = "fresh", status = ChatStatus.RequiresAction, seconds = 1) to NotificationKind.NeedsYou),
            appearing.chats(listOf(chat(id = "a", status = ChatStatus.Waiting, seconds = 0),
                chat(id = "fresh", status = ChatStatus.RequiresAction, seconds = 1))))
    }

    @Test fun `stale timestamps and unchanged statuses never re-alert`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 10)))
        assertTrue(ledger.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 9))).isEmpty())
        assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 10) to NotificationKind.NeedsYou),
            ledger.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 10))))
        assertTrue(ledger.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 12))).isEmpty())
    }

    @Test fun `deferred chats keep their old mark and other rows still publish`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(id = "deferred", status = ChatStatus.Running, seconds = 0),
            chat(id = "other", status = ChatStatus.Running, seconds = 0)))
        val deferredFinished = chat(id = "deferred", status = ChatStatus.Waiting, seconds = 1)
        val otherFinished = chat(id = "other", status = ChatStatus.Waiting, seconds = 1)
        val rows = listOf(deferredFinished, otherFinished)
        assertEquals(listOf(otherFinished to NotificationKind.Finishes), ledger.chats(rows, setOf("deferred")))

        val restored = AlertLedger(ledger.encode())
        assertEquals(listOf(deferredFinished to NotificationKind.Finishes), ledger.chats(rows))
        assertTrue(ledger.chats(rows).isEmpty())
        assertEquals(listOf(deferredFinished to NotificationKind.Finishes), restored.chats(rows))
        assertTrue(restored.chats(rows).isEmpty())
    }

    @Test fun `encoded state survives a restart without duplicate alerts`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        ledger.builds(listOf(workspace()))
        val restored = AlertLedger(ledger.encode())
        assertTrue(restored.chats(listOf(chat(status = ChatStatus.Running, seconds = 1))).isEmpty())
        assertTrue(restored.builds(listOf(workspace())).isEmpty())
        assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 2) to NotificationKind.NeedsYou),
            restored.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 2))))
        assertEquals(listOf(workspace(status = BuildStatus.Failed)), restored.builds(listOf(workspace(status = BuildStatus.Failed))))

        val pending = AlertLedger(AlertLedger().encode())
        assertTrue(pending.chats(listOf(chat(status = ChatStatus.Error, seconds = 0))).isEmpty())
        assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1) to NotificationKind.NeedsYou),
            pending.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1))))
    }

    @Test fun `encoded state holds hashes and statuses but no identifiers or content`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(id = "chat-1", status = ChatStatus.Error, seconds = 1)))
        ledger.builds(listOf(workspace(id = "ws-1", buildId = "build-1", status = BuildStatus.Failed)))
        val encoded = ledger.encode()
        for (secret in listOf("chat-1", "ws-1", "build-1", "Build", "dev")) assertFalse(encoded.contains(secret))
        val data = JSONObject(encoded)
        val rows = data.getJSONArray("rows")
        assertEquals(2, rows.length())
        for (index in 0 until rows.length()) assertEquals(64, rows.getJSONArray(index).getString(0).length)
    }

    @Test fun `foreground chat observations dedupe announced transitions without consuming baselines`() {
        val ledger = AlertLedger()
        val pending = chat(status = ChatStatus.RequiresAction, seconds = 1)
        assertTrue(ledger.foreground(pending))
        assertTrue(ledger.chats(listOf(pending)).isEmpty())
        assertTrue(ledger.chats(listOf(pending)).isEmpty())
        assertEquals(listOf(chat(status = ChatStatus.Error, seconds = 2) to NotificationKind.Failures),
            ledger.chats(listOf(chat(status = ChatStatus.Error, seconds = 2))))

        val announced = AlertLedger()
        announced.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        assertEquals(listOf(chat(status = ChatStatus.Waiting, seconds = 1) to NotificationKind.Finishes),
            announced.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 1))))
        assertFalse(announced.foreground(chat(status = ChatStatus.Waiting, seconds = 1)))
        assertFalse(announced.foreground(chat(status = ChatStatus.Waiting, seconds = 5)))
        assertFalse(announced.foreground(chat(status = ChatStatus.Running, seconds = 4)))
        assertTrue(announced.foreground(chat(status = ChatStatus.RequiresAction, seconds = 6)))

        val raced = AlertLedger()
        raced.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        val waiting = chat(status = ChatStatus.Waiting, seconds = 1)
        assertTrue(raced.foreground(waiting))
        assertTrue(raced.chats(listOf(waiting)).isEmpty())
    }

    @Test fun `foreground build observations dedupe announced failed builds`() {
        val ledger = AlertLedger()
        val failed = workspace(status = BuildStatus.Failed)
        assertTrue(ledger.foreground(failed))
        assertTrue(ledger.builds(listOf(failed)).isEmpty())
        assertTrue(ledger.builds(listOf(failed)).isEmpty())
        val retry = workspace(buildId = "retry", status = BuildStatus.Failed)
        assertEquals(listOf(retry), ledger.builds(listOf(retry)))
        assertFalse(ledger.foreground(retry))
        assertTrue(ledger.foreground(workspace(status = BuildStatus.Starting)))

        val announced = AlertLedger()
        announced.builds(listOf(workspace()))
        assertEquals(listOf(workspace(status = BuildStatus.Failed)), announced.builds(listOf(workspace(status = BuildStatus.Failed))))
        assertTrue(announced.builds(listOf(workspace(status = BuildStatus.Failed))).isEmpty())
        val restored = AlertLedger(announced.encode())
        assertTrue(restored.builds(listOf(workspace(status = BuildStatus.Failed))).isEmpty())
        assertFalse(announced.foreground(workspace(status = BuildStatus.Failed)))
        assertTrue(announced.foreground(workspace(buildId = "retry", status = BuildStatus.Failed)))
    }

    @Test fun `missed intervals coalesce to one transition and do not replay after restart`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 1)))
        val latest = chat(status = ChatStatus.Waiting, seconds = 21_600)
        assertEquals(listOf(latest to NotificationKind.Finishes), ledger.chats(listOf(latest)))
        val restored = AlertLedger(ledger.encode())
        assertTrue(restored.chats(listOf(latest)).isEmpty())
        assertFalse(restored.foreground(latest))
    }

    @Test fun `stored state stays bounded`() {
        val ledger = AlertLedger()
        ledger.chats(emptyList())
        ledger.builds(emptyList())
        for (index in 0 until 1_100) {
            ledger.chats(listOf(chat(id = "chat-$index", status = ChatStatus.RequiresAction, seconds = index.toLong())))
            ledger.builds(listOf(workspace(id = "ws-$index", buildId = "build-$index", status = BuildStatus.Failed)))
        }
        val data = JSONObject(ledger.encode())
        assertEquals(256, data.getJSONArray("rows").length())
    }

    @Test fun `malformed encoded state restarts quietly`() {
        for (encoded in listOf("not json", "{}", """{"chats":true,"rows":[{}]}""")) {
            val ledger = AlertLedger(encoded)
            assertTrue(ledger.chats(listOf(chat(status = ChatStatus.Error, seconds = 0))).isEmpty())
            assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1) to NotificationKind.NeedsYou),
                ledger.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 1))))
        }
    }
}
