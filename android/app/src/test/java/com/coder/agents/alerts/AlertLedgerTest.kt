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

    private fun message(id: String, seconds: Long, unread: Boolean = true, template: String = agentMessageTemplate) =
        InboxItem(id = id, content = "Body", created = Instant.ofEpochSecond(seconds), unread = unread,
            actions = emptyList(), title = "Title", template = template)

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

    @Test fun `message pages keep a quiet baseline and deduplicate`() {
        val ledger = AlertLedger()
        val first = message("first", 1)
        assertTrue(ledger.messages(listOf(first)).isEmpty())
        val second = message("second", 2)
        assertEquals(listOf(second), ledger.messages(listOf(first, second)))
        assertTrue(ledger.messages(listOf(first, second)).isEmpty())
    }

    @Test fun `other pages do not hide an older unread agent message`() {
        val ledger = AlertLedger()
        assertTrue(ledger.messages(listOf(message("first", 1))).isEmpty())
        val others = List(25) { index -> message("other-$index", 10L + index, template = "other") }
        assertTrue(ledger.messages(others).isEmpty())
        val missed = message("missed", 2)
        assertEquals(listOf(missed), ledger.messages(listOf(missed)))
        assertTrue(ledger.messages(listOf(missed)).isEmpty())
    }

    @Test fun `a first page of other entries keeps an older agent message quiet`() {
        val ledger = AlertLedger()
        assertTrue(ledger.messages(listOf(message("other", 10, template = "other"))).isEmpty())
        assertTrue(ledger.messages(listOf(message("old", 2))).isEmpty())
    }

    @Test fun `message baseline never moves back to older agent pages`() {
        val ledger = AlertLedger()
        assertTrue(ledger.messages(listOf(message("new", 10))).isEmpty())
        assertTrue(ledger.messages(listOf(message("older", 5))).isEmpty())
        val since = JSONObject(ledger.encode()).getJSONObject("messages").getString("since")
        assertEquals(Instant.ofEpochSecond(10).toString(), since)
    }

    @Test fun `message live frames and pages share one remembered ID`() {
        val liveFirst = AlertLedger()
        val live = message("live", 1)
        assertTrue(liveFirst.message(live))
        assertTrue(liveFirst.messages(listOf(live)).isEmpty())

        val pageFirst = AlertLedger()
        pageFirst.messages(listOf(message("base", 0)))
        assertTrue(pageFirst.message(live))
        assertTrue(pageFirst.messages(listOf(live)).isEmpty())
    }

    @Test fun `read messages and unread transitions never alert again`() {
        val ledger = AlertLedger()
        assertTrue(ledger.messages(emptyList()).isEmpty())
        val read = message("read", 1, unread = false)
        assertFalse(ledger.message(read))
        assertFalse(ledger.message(read.copy(unread = true)))
        val unread = message("unread", 2)
        assertTrue(ledger.message(unread))
        assertFalse(ledger.message(unread.copy(unread = false)))
        assertFalse(ledger.message(unread))
    }

    @Test fun `message pages return oldest first including equal timestamps`() {
        val ledger = AlertLedger()
        ledger.messages(emptyList())
        val late = message("late", 2)
        val first = message("first", 1)
        val second = message("second", 1)
        assertEquals(listOf(first, second, late), ledger.messages(listOf(late, first, second)))
    }

    @Test fun `empty first pages and forgetMessages establish a new baseline`() {
        val empty = AlertLedger()
        assertTrue(empty.messages(emptyList()).isEmpty())
        val fresh = message("fresh", 1)
        assertEquals(listOf(fresh), empty.messages(listOf(fresh)))

        val ledger = AlertLedger()
        val old = message("old", 1)
        ledger.messages(listOf(old))
        ledger.forgetMessages()
        assertTrue(ledger.messages(listOf(old)).isEmpty())
        val new = message("new", 2)
        assertEquals(listOf(new), ledger.messages(listOf(old, new)))
    }

    @Test fun `message ledger keeps only the last hundred hashes`() {
        val ledger = AlertLedger()
        for (index in 0..100) assertTrue(ledger.message(message("m$index", index.toLong())))
        val encoded = ledger.encode()
        val ids = JSONObject(encoded).getJSONObject("messages").getJSONArray("ids")
        assertEquals(100, ids.length())
        for (index in 0 until ids.length()) assertEquals(64, ids.getString(index).length)
        assertFalse(encoded.contains("message/m0"))
        assertTrue(ledger.message(message("m0", 0)))
    }

    @Test fun `other live notifications do not evict remembered agent messages`() {
        val ledger = AlertLedger()
        val remembered = message("agent", 0)
        assertTrue(ledger.message(remembered))
        repeat(101) { index ->
            assertFalse(ledger.message(message("other-$index", index.toLong(), template = "other")))
        }
        assertFalse(ledger.message(remembered))
    }

    @Test fun `message state survives encoding and legacy ledgers stay compatible`() {
        val ledger = AlertLedger()
        ledger.chats(listOf(chat(status = ChatStatus.Running, seconds = 0)))
        ledger.messages(listOf(message("base", 1)))
        val fresh = message("fresh", 2)
        assertEquals(listOf(fresh), ledger.messages(listOf(fresh)))
        val restored = AlertLedger(ledger.encode())
        assertTrue(restored.messages(listOf(fresh)).isEmpty())
        assertTrue(restored.message(message("live", 3)))

        val state = JSONObject(ledger.encode())
        state.remove("messages")
        val legacy = AlertLedger(state.toString())
        assertEquals(listOf(chat(status = ChatStatus.RequiresAction, seconds = 3) to NotificationKind.NeedsYou),
            legacy.chats(listOf(chat(status = ChatStatus.RequiresAction, seconds = 3))))
        assertTrue(legacy.messages(listOf(message("old", 4))).isEmpty())
    }

    @Test fun `announced questions survive encoding and legacy ledgers`() {
        val ledger = AlertLedger()
        assertFalse(ledger.announced("chat", "q"))
        assertTrue(ledger.announce("chat", "q"))
        assertFalse(ledger.announce("chat", "q"))
        assertTrue(ledger.announced("chat", "q"))
        assertFalse(ledger.announced("other", "q"))

        val encoded = ledger.encode()
        assertTrue(AlertLedger(encoded).announced("chat", "q"))
        assertFalse(encoded.contains("chat/q"))
        val state = JSONObject(encoded)
        state.remove("questions")
        assertFalse(AlertLedger(state.toString()).announced("chat", "q"))
    }

    @Test fun `announced question ledger keeps only the last hundred hashes`() {
        val ledger = AlertLedger()
        for (index in 0 until 100) assertTrue(ledger.announce("chat", "q$index"))
        assertFalse(ledger.announce("chat", "q0"))
        assertEquals(100, JSONObject(ledger.encode()).getJSONArray("questions").length())
        assertTrue(ledger.announced("chat", "q0"))
        assertTrue(ledger.announce("chat", "q100"))
        val questions = JSONObject(ledger.encode()).getJSONArray("questions")
        assertEquals(100, questions.length())
        for (index in 0 until questions.length()) assertEquals(64, questions.getString(index).length)
        assertFalse(ledger.announced("chat", "q0"))
        assertTrue(ledger.announced("chat", "q100"))
    }

    @Test fun `running question marks survive encoding and legacy ledgers`() {
        val ledger = AlertLedger()
        assertTrue(ledger.announceWhileRunning("chat", "q"))
        assertTrue(ledger.announcedWhileRunning("chat", "q"))
        assertTrue(ledger.hasRunningQuestion("chat"))
        assertFalse(ledger.announcedWhileRunning("chat", "other"))
        val restored = AlertLedger(ledger.encode())
        assertTrue(restored.announcedWhileRunning("chat", "q"))
        val state = JSONObject(ledger.encode())
        state.remove("turn_questions")
        assertFalse(AlertLedger(state.toString()).hasRunningQuestion("chat"))
        assertTrue(ledger.endTurn("chat"))
        assertFalse(ledger.hasRunningQuestion("chat"))
        assertFalse(ledger.endTurn("chat"))
    }

    @Test fun `running question marks keep one question per chat and stay bounded`() {
        val ledger = AlertLedger()
        for (index in 0..100) assertTrue(ledger.announceWhileRunning("chat$index", "q"))
        assertEquals(100, JSONObject(ledger.encode()).getJSONArray("turn_questions").length())
        assertFalse(ledger.hasRunningQuestion("chat0"))
        assertTrue(ledger.announceWhileRunning("chat100", "new"))
        assertFalse(ledger.announcedWhileRunning("chat100", "q"))
        assertTrue(ledger.announcedWhileRunning("chat100", "new"))
        assertEquals(100, JSONObject(ledger.encode()).getJSONArray("turn_questions").length())
        assertFalse(ledger.encode().contains("chat100"))
    }

    @Test fun `a second running question takes the mark and keeps the first announced`() {
        val ledger = AlertLedger()
        assertTrue(ledger.announce("chat", "first"))
        assertTrue(ledger.announceWhileRunning("chat", "first"))
        assertTrue(ledger.announce("chat", "second"))
        assertTrue(ledger.announceWhileRunning("chat", "second"))

        assertTrue(ledger.announced("chat", "first"))
        assertTrue(ledger.announced("chat", "second"))
        assertFalse(ledger.announcedWhileRunning("chat", "first"))
        assertTrue(ledger.announcedWhileRunning("chat", "second"))
        assertTrue(ledger.hasRunningQuestion("chat"))
    }
}
