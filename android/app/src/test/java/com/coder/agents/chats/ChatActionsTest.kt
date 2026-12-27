package com.coder.agents.chats

import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.wire.nilUuid
import java.time.Instant
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatActionsTest {
    private val chat = ChatSummary("one", "Title", ChatStatus.Waiting, Instant.EPOCH, ownerId = "me", organizationId = "org")
    private val requests = ConversationRequests("https://example.org".toHttpUrl(), "chat number")

    @Test fun `child owner and non-owner sets are distinct even when parent id is omitted inside a family`() {
        val root = decodeChatPage("""[{"id":"c","title":"Root","owner_id":"me","organization_id":"org",
            "status":"waiting","updated_at":"2026-01-01T00:00:00Z","pin_order":4,"workspace_id":"w",
            "diff_status":{"head_branch":"branch"},"children":[{"id":"child","owner_id":"me","title":"Sub",
            "status":"running","updated_at":"2026-01-01T00:00:00Z","has_unread":true}]}]""", search = true).rows.single()
        assertEquals("w", root.workspaceId)
        assertEquals("org", root.organizationId)
        assertEquals("branch", root.headBranch)
        assertEquals(listOf(ChatAction.CopyId, ChatAction.CopyBranch), root.actions("someone", false))
        assertEquals(listOf(ChatAction.Unpin, ChatAction.MarkUnread, ChatAction.Rename, ChatAction.Move,
            ChatAction.CopyId, ChatAction.CopyBranch, ChatAction.Archive, ChatAction.ArchiveAndDelete), root.actions("me", false))
        assertFalse(root.enabled(ChatAction.Archive))
        assertEquals(listOf(ChatAction.MarkRead, ChatAction.Rename, ChatAction.CopyId), root.children.single().actions("me", false))
        assertEquals(listOf(ChatAction.CopyId), chat.copy(ownerId = null).actions("me", false))
        assertEquals(listOf(ChatAction.CopyId), chat.copy(id = "..").actions("me", false))
        assertEquals(listOf(ChatAction.OpenWindow, ChatAction.CopyId), chat.actions("someone", false, windows = true))
        assertEquals(listOf(ChatAction.CopyId), chat.actions("someone", false, listRow = false, windows = true))
        assertEquals(listOf(ChatAction.CopyId, ChatAction.Unarchive), chat.copy(archived = true).actions("me", true))
        assertEquals(listOf(ChatAction.MarkUnread, ChatAction.CopyId, ChatAction.Unarchive), chat.copy(archived = true).actions("me", false))
    }

    @Test fun `deleting the workspace needs an own root chat with one that could be archived`() {
        val bound = chat.copy(workspaceId = "w")
        assertEquals(listOf(ChatAction.Archive, ChatAction.ArchiveAndDelete), bound.actions("me", true).takeLast(2))
        assertFalse(ChatAction.ArchiveAndDelete in chat.actions("me", true))
        assertFalse(ChatAction.ArchiveAndDelete in bound.copy(archived = true).actions("me", true))
        assertFalse(ChatAction.ArchiveAndDelete in bound.copy(parentId = "root").actions("me", true))
        assertFalse(ChatAction.ArchiveAndDelete in bound.actions("someone", true))
        assertFalse(bound.copy(status = ChatStatus.Running).enabled(ChatAction.ArchiveAndDelete))
    }

    @Test fun `an active child takes precedence over paused when deciding whether the family may move`() {
        val paused = chat.copy(children = listOf(chat.copy(id = "sub", status = ChatStatus.Paused)))
        assertTrue(paused.enabled(ChatAction.Move))
        assertFalse(paused.enabled(ChatAction.Archive))
        assertTrue(chat.copy(status = ChatStatus.Error).enabled(ChatAction.Archive))
        for (status in listOf(ChatStatus.Running, ChatStatus.RequiresAction, ChatStatus.Interrupting)) {
            val busy = paused.copy(children = paused.children + chat.copy(id = "busy", status = status))
            assertFalse(busy.enabled(ChatAction.Move))
            assertFalse(busy.enabled(ChatAction.Archive))
            assertFalse(chat.copy(status = status).enabled(ChatAction.Move))
        }
        val allowed = ChatProject("p", "Allowed", "org")
        val projects = listOf(allowed, allowed.copy(id = nilUuid), allowed.copy(organization = null), allowed.copy(organization = "other"))
        assertEquals(listOf(allowed), chat.projectChoices(projects))
        assertTrue(chat.copy(organizationId = null).projectChoices(projects).isEmpty())
    }

    @Test fun `only web links without credentials can launch and legacy PR numbers skip repository content routes`() {
        val diff = ChatDiff(DiffRef("", ""), "open", "https://example.org/group/org/repo/pull/123/files", 3, 2)
        assertEquals("123", diff.pullNumber)
        assertEquals("6", diff.copy(number = 6).pullNumber)
        assertNull(diff.copy(url = "https://example.org/org/repo/blob/main/pull/3").pullNumber)
        assertNull(diff.copy(state = "").pullRequest)
        for (url in listOf("intent://open", "javascript:void(0)", "file:///etc/hosts", "https://name:pass@example.org", null)) {
            assertNull(diff.copy(url = url).pullRequest)
        }
        assertEquals(listOf(ChatAction.ViewPullRequest, ChatAction.CopyId), chat.copy(diffs = listOf(diff)).actions("other", false))
    }

    @Test fun `only the toolbar hides a selected row's pull request`() {
        val link = ChatDiff(DiffRef("", ""), "open", "https://example.org/team/repo/pull/123", 1, 0)
        val row = chat.copy(diffs = listOf(link))
        for (user in listOf("me", "other")) {
            val selected = row.actions(user, current = true)
            assertTrue(ChatAction.ViewPullRequest in selected)
            assertFalse(ChatAction.MarkUnread in selected)
            assertEquals(selected - ChatAction.ViewPullRequest, row.actions(user, current = true, listRow = false))
        }
    }

    @Test fun `writes send exactly one field or an empty title proposal request`() {
        fun check(edit: ChatEdit, body: String) {
            val request = requests.change(edit)
            assertEquals("PATCH", request.method)
            assertEquals("/api/v2/chats/chat%20number", request.url.encodedPath)
            assertEquals(body, Buffer().also { request.body!!.writeTo(it) }.readUtf8())
        }
        check(ChatEdit.Pin(true), """{"pin_order":1}""")
        check(ChatEdit.Pin(false), """{"pin_order":0}""")
        check(ChatEdit.Reorder(2), """{"pin_order":2}""")
        check(ChatEdit.Read(true), """{"read":true}""")
        check(ChatEdit.Read(false), """{"read":false}""")
        check(ChatEdit.Rename(" Title  "), """{"title":"Title"}""")
        check(ChatEdit.Move("id"), """{"project_id":"id"}""")
        check(ChatEdit.Move(null), """{"project_id":"00000000-0000-0000-0000-000000000000"}""")
        check(ChatEdit.Archive(false), """{"archived":false}""")
        check(ChatEdit.Archive(true), """{"archived":true}""")
        assertThrows(IllegalArgumentException::class.java) { requests.change(ChatEdit.Move(nilUuid)) }
        assertThrows(IllegalArgumentException::class.java) { requests.change(ChatEdit.Rename(" ")) }
        assertThrows(IllegalArgumentException::class.java) { requests.change(ChatEdit.Rename("x".repeat(201))) }
        val proposal = requests.proposeTitle()
        assertEquals("POST", proposal.method)
        assertEquals("/api/v2/chats/chat%20number/title/propose", proposal.url.encodedPath)
        assertEquals(0L, proposal.body!!.contentLength())
    }

    @Test fun `move up and move down hide at the pinned ends`() {
        assertEquals(PinMoves(null, 2), PinMoves.pinned(0, 3))
        assertEquals(PinMoves(1, 3), PinMoves.pinned(1, 3))
        assertEquals(PinMoves(2, null), PinMoves.pinned(2, 3))
        assertEquals(PinMoves.none, PinMoves.pinned(0, 1))
        assertEquals(PinMoves.none, PinMoves.pinned(3, 3))
        assertEquals(PinMoves.none, PinMoves.pinned(-1, 3))
        val mine = chat.copy(pinOrder = 1)
        val shared = chat.copy(id = "shared", pinOrder = 2, ownerId = "other")
        val rows = listOf(mine, shared, chat.copy(id = "last", pinOrder = 3))
        assertEquals(PinMoves(1, null), rows.pinMoves("last", "me"))
        assertEquals(PinMoves(null, 2), rows.pinMoves(mine.id, "me"))
        // Another user's pin is never in the owner's order (pinnedChats.ts).
        assertEquals(PinMoves.none, rows.pinMoves(shared.id, "me"))
        assertEquals(PinMoves.none, rows.pinMoves("missing", "me"))
    }

    @Test fun `the subagent disclosure mirrors expansion state on roots with visible children only`() {
        val child = chat.copy(id = "sub", status = ChatStatus.Running, parentId = "one")
        val parent = chat.copy(children = listOf(child), unread = true)
        val shared = parent.copy(ownerId = "other")
        val selected = parent.actions("me", current = true, subagentsExpanded = true)
        assertEquals(listOf(ChatAction.Pin, ChatAction.Rename, ChatAction.Move, ChatAction.HideSubagents,
            ChatAction.CopyId, ChatAction.Archive), selected)
        assertEquals(selected - ChatAction.HideSubagents, parent.actions("me", current = true))
        assertEquals(listOf(ChatAction.HideSubagents, ChatAction.CopyId),
            shared.actions("me", current = false, subagentsExpanded = true))
        assertEquals(listOf(ChatAction.ShowSubagents, ChatAction.CopyId),
            shared.actions("me", current = true, subagentsExpanded = false))
        val nested = child.copy(children = listOf(chat.copy(id = "grand")))
        for (row in listOf(chat, nested)) {
            assertEquals(row.actions("me", current = false), row.actions("me", current = false, subagentsExpanded = false))
        }
        assertTrue(parent.enabled(ChatAction.ShowSubagents))
        assertTrue(parent.enabled(ChatAction.HideSubagents))
    }

    @Test fun `offline enables only local actions for an idle owned chat`() {
        val local = setOf(ChatAction.ShowSubagents, ChatAction.HideSubagents, ChatAction.OpenWindow,
            ChatAction.ViewPullRequest, ChatAction.CopyId, ChatAction.CopyBranch)
        for (action in ChatAction.entries) {
            assertEquals(action.name, action in local, chat.enabled(action, online = false))
        }
    }

    @Test fun `online keeps a working chat archive disabled and rename enabled`() {
        val working = chat.copy(status = ChatStatus.Running)
        assertFalse(working.enabled(ChatAction.Archive, online = true))
        assertTrue(working.enabled(ChatAction.Rename, online = true))
    }
}
