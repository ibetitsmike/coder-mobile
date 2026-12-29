package com.coder.agents.alerts

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.time.Instant
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertLedgerTest {
    private fun chat(id: String = "chat", status: ChatStatus, seconds: Long, unread: Boolean = false,
        createdAt: Instant? = null) = ChatSummary(id, "Build", status, Instant.ofEpochSecond(seconds),
        unread = unread, ownerId = "me", createdAt = createdAt)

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

    @Test fun `unread idle and failed rows alert once for a short turn`() {
        for ((status, kind) in listOf(ChatStatus.Waiting to NotificationKind.Finishes,
            ChatStatus.Error to NotificationKind.Failures)) {
            val ledger = AlertLedger()
            ledger.chats(listOf(chat(status = status, seconds = 0)))
            val finished = chat(status = status, seconds = 1, unread = true)
            assertEquals(listOf(finished to kind), ledger.chats(listOf(finished)))
            assertTrue(ledger.chats(listOf(finished)).isEmpty())
        }
    }

    @Test fun `unread needs a newer update and a previously read mark`() {
        val sameTime = AlertLedger()
        sameTime.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0)))
        assertTrue(sameTime.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0, unread = true))).isEmpty())

        val read = AlertLedger()
        read.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0)))
        assertTrue(read.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 1))).isEmpty())

        val alreadyUnread = AlertLedger()
        alreadyUnread.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0, unread = true)))
        assertTrue(alreadyUnread.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 1, unread = true))).isEmpty())
    }

    @Test fun `read refresh and a read check allow the next short turn`() {
        val first = chat(status = ChatStatus.Waiting, seconds = 1, unread = true)
        val second = chat(status = ChatStatus.Waiting, seconds = 2, unread = true)

        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0)))
        assertEquals(listOf(first to NotificationKind.Finishes), ledger.chats(listOf(first)))
        assertTrue(ledger.read("chat"))
        assertFalse(ledger.read("chat"))
        assertEquals(listOf(second to NotificationKind.Finishes), ledger.chats(listOf(second)))

        val refreshed = AlertLedger()
        refreshed.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0)))
        refreshed.chats(listOf(first))
        assertTrue(refreshed.refresh(chat(status = ChatStatus.Waiting, seconds = 1)))
        assertFalse(refreshed.refresh(chat(status = ChatStatus.Waiting, seconds = 1)))
        assertEquals(listOf(second to NotificationKind.Finishes), refreshed.chats(listOf(second)))

        val checked = AlertLedger()
        checked.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0)))
        checked.chats(listOf(first))
        assertTrue(checked.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 1))).isEmpty())
        assertEquals(listOf(second to NotificationKind.Finishes), checked.chats(listOf(second)))
    }

    @Test fun `interrupting suppresses unseen turns but requires action does not`() {
        val interrupted = AlertLedger()
        interrupted.chats(listOf(chat(status = ChatStatus.Interrupting, seconds = 0)))
        assertTrue(interrupted.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 1, unread = true))).isEmpty())

        val action = AlertLedger()
        action.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 0, unread = true)))
        val finished = chat(status = ChatStatus.Waiting, seconds = 1, unread = true)
        assertEquals(listOf(finished to NotificationKind.Finishes), action.chats(listOf(finished)))
    }

    @Test fun `new chats use creation time and the first check stays quiet`() {
        val seen = chat(id = "seen", status = ChatStatus.Running, seconds = 10)
        fun baseline() = AlertLedger().also { it.chats(listOf(seen)) }

        val fresh = chat(id = "fresh", status = ChatStatus.Waiting, seconds = 11, unread = true,
            createdAt = Instant.ofEpochSecond(11))
        assertEquals(listOf(fresh to NotificationKind.Finishes), baseline().chats(listOf(seen, fresh)))
        val failedFresh = chat(id = "failed-fresh", status = ChatStatus.Error, seconds = 11, unread = true,
            createdAt = Instant.ofEpochSecond(11))
        assertEquals(listOf(failedFresh to NotificationKind.Failures), baseline().chats(listOf(seen, failedFresh)))

        val old = chat(id = "old", status = ChatStatus.Waiting, seconds = 9, unread = true,
            createdAt = Instant.ofEpochSecond(9))
        val unknown = chat(id = "unknown", status = ChatStatus.Waiting, seconds = 11, unread = true)
        assertTrue(baseline().chats(listOf(seen, old)).isEmpty())
        assertTrue(baseline().chats(listOf(seen, unknown)).isEmpty())

        val first = AlertLedger()
        val unread = chat(status = ChatStatus.Waiting, seconds = 1, unread = true,
            createdAt = Instant.ofEpochSecond(1))
        assertTrue(first.chats(listOf(unread)).isEmpty())
        assertTrue(first.chats(listOf(unread)).isEmpty())
    }

    @Test fun `a chat that fails without unread still alerts once`() {
        val ledger = AlertLedger()
        val seen = chat(id = "seen", status = ChatStatus.Running, seconds = 0)
        assertTrue(ledger.chats(listOf(seen)).isEmpty())
        val failed = chat(id = "failed", status = ChatStatus.Error, seconds = 1, unread = false)
        val rows = listOf(seen, failed)
        assertEquals(listOf(failed to NotificationKind.Failures), ledger.chats(rows))
        assertTrue(ledger.chats(rows).isEmpty())
        assertTrue(AlertLedger().chats(rows).isEmpty())
    }

    @Test fun `foreground unread source and open turns stay quiet`() {
        val finished = chat(status = ChatStatus.Waiting, seconds = 1, unread = true)
        assertTrue(foregroundUnread(finished, null, emptyList(), markedUnread = false))
        assertFalse(foregroundUnread(finished, "status_change", listOf(finished.id), markedUnread = true))
        assertTrue(foregroundUnread(finished, "status_change", emptyList(), markedUnread = false))
        assertFalse(foregroundUnread(finished, "title_change", emptyList(), markedUnread = false))
        assertTrue(foregroundUnread(finished, "title_change", emptyList(), markedUnread = true))

        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        val unread = foregroundUnread(finished, "status_change", listOf(finished.id), markedUnread = true)
        assertFalse(unread)
        ledger.foreground(finished, unread)
        val restored = AlertLedger(ledger.encode())
        val next = finished.copy(unread = true)
        assertTrue(ledger.chats(listOf(next)).isEmpty())
        assertTrue(restored.chats(listOf(next)).isEmpty())
    }

    @Test fun `foreground dedupes a turn announced by a check`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        val finished = chat(status = ChatStatus.Waiting, seconds = 1, unread = true)
        assertEquals(NotificationKind.Finishes, ledger.chats(listOf(finished)).single().second)
        assertFalse(ledger.foreground(finished))
    }

    @Test fun `deferred new and known chats retain their next check`() {
        val freshLedger = AlertLedger()
        val otherRunning = chat(id = "other", status = ChatStatus.Running, seconds = 0)
        freshLedger.chats(listOf(otherRunning))
        val fresh = chat(id = "fresh", status = ChatStatus.Waiting, seconds = 1, unread = true,
            createdAt = Instant.ofEpochSecond(1))
        val otherFinished = chat(id = "other", status = ChatStatus.Waiting, seconds = 2)
        val freshRows = listOf(fresh, otherFinished)
        assertEquals(listOf(otherFinished to NotificationKind.Finishes),
            freshLedger.chats(freshRows, setOf("fresh")))
        assertEquals(listOf(fresh to NotificationKind.Finishes), freshLedger.chats(freshRows))

        val knownLedger = AlertLedger()
        val initial = chat(id = "known", status = ChatStatus.Waiting, seconds = 0)
        knownLedger.chats(listOf(initial, otherRunning))
        val deferred = chat(id = "known", status = ChatStatus.Waiting, seconds = 1, unread = true)
        val knownRows = listOf(deferred, otherFinished)
        assertEquals(listOf(otherFinished to NotificationKind.Finishes),
            knownLedger.chats(knownRows, setOf("known")))
        assertEquals(listOf(deferred to NotificationKind.Finishes), knownLedger.chats(knownRows))
    }

    @Test fun `four element rows default to unread and can be read`() {
        val original = AlertLedger()
        original.chats(listOf(chat(status = ChatStatus.Waiting, seconds = 0),
            chat(id = "broken", status = ChatStatus.Error, seconds = 0)))
        val state = JSONObject(original.encode())
        val rows = state.getJSONArray("rows")
        val legacyRows = JSONArray()
        for (index in 0 until rows.length()) {
            val row = rows.getJSONArray(index)
            legacyRows.put(JSONArray().put(row.getString(0)).put(row.getString(1)).put(row.getString(2))
                .put(row.getBoolean(3)))
        }
        val ledger = AlertLedger(state.put("rows", legacyRows).toString())
        val newer = listOf(chat(status = ChatStatus.Waiting, seconds = 1, unread = true),
            chat(id = "broken", status = ChatStatus.Error, seconds = 1, unread = true))
        assertTrue(ledger.chats(newer).isEmpty())
        assertTrue(ledger.read("chat"))
        val next = chat(status = ChatStatus.Waiting, seconds = 2, unread = true)
        assertEquals(listOf(next to NotificationKind.Finishes), ledger.chats(listOf(next, newer[1])))
    }

    @Test fun `read and refresh change only unread on an existing mark`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(id = "first", status = ChatStatus.Waiting, seconds = 1, unread = true),
            chat(id = "second", status = ChatStatus.Waiting, seconds = 2, unread = true)))
        fun keys() = JSONObject(ledger.encode()).getJSONArray("rows").let { rows ->
            List(rows.length()) { rows.getJSONArray(it).getString(0) }
        }
        val before = keys()
        assertTrue(ledger.read("first"))
        assertFalse(ledger.read("first"))
        assertFalse(ledger.read("missing"))
        assertFalse(ledger.refresh(chat(id = "second", status = ChatStatus.Waiting, seconds = 1)))
        assertFalse(ledger.refresh(chat(id = "missing", status = ChatStatus.Waiting, seconds = 2)))
        assertTrue(ledger.refresh(chat(id = "second", status = ChatStatus.Waiting, seconds = 2)))
        assertFalse(ledger.refresh(chat(id = "second", status = ChatStatus.Waiting, seconds = 2)))
        assertEquals(before, keys())
    }
}
