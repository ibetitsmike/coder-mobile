package com.coder.agents.chats

import java.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatSharingTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val chat = ChatSummary("chat", "Title", "waiting", Instant.EPOCH,
        ownerId = "me", organizationId = "org")

    private class FakeSource(
        private val acls: MutableMap<String, ChatAcl> = mutableMapOf(),
        var aclFailure: Exception? = null,
        var directoryFailure: Exception? = null,
        var allowed: Boolean = true,
    ) : ChatSource {
        val changes = mutableListOf<Pair<String, AclChange>>()
        var refetches = 0
        override val userId = "me"
        override val origin = "https://coder.example.com".toHttpUrl()
        override val writes = ChatWrites { _, _ -> }
        override suspend fun propose(id: String) = "proposed"
        override suspend fun workspaceName(chat: ChatSummary): String? = null
        override suspend fun page(query: ChatQuery, offset: Int) = ChatPage(emptyList(), 0)
        override suspend fun projects(): List<ChatProject> = emptyList()
        override suspend fun showsCost() = false
        override suspend fun chatCost(root: String): ChatCost? = null
        override suspend fun chatAcl(chatId: String): ChatAcl {
            refetches++
            aclFailure?.let { throw it }
            return acls[chatId] ?: ChatAcl()
        }
        override suspend fun changeAcl(chatId: String, edit: AclChange) {
            changes.add(chatId to edit)
            aclFailure?.let { throw it }
            val current = acls[chatId] ?: ChatAcl()
            acls[chatId] = when (edit) {
                is AclChange.User -> if (edit.read) {
                    current.copy(users = current.users + ChatAclUser(edit.id, edit.id, null, "read"))
                } else {
                    current.copy(users = current.users.filter { it.id != edit.id })
                }
                is AclChange.Group -> if (edit.read) {
                    current.copy(groups = current.groups +
                        ChatAclGroup(edit.id, edit.id, edit.id, 1, "org", "read"))
                } else {
                    current.copy(groups = current.groups.filter { it.id != edit.id })
                }
            }
        }
        override suspend fun shareDirectory(organization: String): ShareDirectory {
            directoryFailure?.let { throw it }
            return ShareDirectory(
                members = listOf(
                    ShareMember("me", "demo", "Demo User", "demo@example.com"),
                    ShareMember("u", "sam", "Sam Ortiz", "sam@example.com"),
                    ShareMember("u2", "lena", null, "lena@example.com"),
                ),
                groups = listOf(
                    ShareGroup("g", "release", "Release managers", 4, organization),
                    ShareGroup("g2", "platform", "Platform team", 7, organization),
                ),
            )
        }
        override suspend fun shareAllowed(chat: ChatSummary) = allowed
        override suspend fun watch(onOpen: () -> Unit, onUpdate: (ChatWatch) -> Unit) = Unit
    }

    @Test fun `the acl decodes users and groups and tolerates missing fields`() {
        val acl = decodeChatAcl("""
            {"users":[{"id":"u","username":"sam","name":"Sam Ortiz","role":"read"},
                      {"id":"u2","username":"lena","role":"admin"}],
             "groups":[{"id":"g","name":"release","display_name":"Release managers",
                        "total_member_count":4,"organization_id":"org","role":"read"}]}
        """.trimIndent())
        assertEquals(listOf("u", "u2"), acl.users.map { it.id })
        assertEquals("admin", acl.users[1].role)
        assertEquals("Release managers", acl.groups.single().displayName)
        assertEquals(4, acl.groups.single().totalMemberCount)
        assertEquals("org", acl.groups.single().organizationId)
        assertEquals(ChatAcl(), decodeChatAcl("{}"))
        val sparse = decodeChatAcl("""{"users":[{"id":"u","username":"sam"}],"groups":[{"id":"g","name":"g"}]}""")
        assertNull(sparse.users.single().name)
        assertEquals("", sparse.users.single().role)
        assertEquals(0, sparse.groups.single().totalMemberCount)
    }

    @Test fun `the picker directory decodes members and groups`() {
        val directory = decodeShareDirectory(
            """{"members":[{"user_id":"u","username":"sam","name":"Sam Ortiz","email":"sam@example.com"}],"count":1}""",
            """[{"id":"g","name":"release","display_name":"Release managers","total_member_count":4,
                "organization_id":"org"},{"id":"g2","name":"everyone"}]""",
        )
        assertEquals("u", directory.members.single().id)
        assertEquals("sam@example.com", directory.members.single().email)
        assertEquals("Release managers", directory.groups[0].displayName)
        assertNull(directory.groups[1].displayName.orEmpty().ifBlank { null })
        assertEquals("", directory.groups[1].displayName)
    }

    @Test fun `picker options list groups first and leave out shared entries and the current user`() {
        val directory = ShareDirectory(
            members = listOf(
                ShareMember("me", "demo", "Demo User", null),
                ShareMember("u", "sam", "Sam Ortiz", "sam@example.com"),
                ShareMember("u2", "lena", null, "lena@example.com"),
            ),
            groups = listOf(
                ShareGroup("g", "release", "Release managers", 4, "org"),
                ShareGroup("g2", "platform", "Platform team", 7, "org"),
            ),
        )
        val acl = ChatAcl(
            users = listOf(ChatAclUser("u", "sam", "Sam Ortiz", "read")),
            groups = listOf(ChatAclGroup("g2", "platform", "Platform team", 7, "org", "read")),
        )
        assertEquals(listOf("g", "u2"), shareOptions(directory, acl, "me", "").map { it.id })
        // Users match on name, username or email; groups on display or group name.
        assertEquals(listOf("u2"), shareOptions(directory, acl, "me", "LENA").map { it.id })
        // A shared entry never reappears, even when the query matches it.
        assertEquals(emptyList<String>(), shareOptions(directory, acl, "me", "ortiz").map { it.id })
        assertEquals(listOf("u2"), shareOptions(directory, acl, "other", "example").map { it.id })
        assertEquals(listOf("g"), shareOptions(directory, acl, "me", "release").map { it.id })
        assertEquals(listOf("g", "u2"), shareOptions(directory, acl, "me", "  ").map { it.id })
        // A blank user id excludes nobody extra.
        assertEquals(listOf("g", "me", "u2"), shareOptions(directory, acl, "", "").map { it.id })
    }

    @Test fun `requests hit the acl and directory routes with exact bodies`() {
        val requests = ChatSharingRequests(origin)
        val aclUrl = requests.acl("chat")
        assertEquals("/api/v2/chats/chat/acl", aclUrl.encodedPath)
        assertEquals(listOf("api", "v2", "chats", "chat", "acl"), aclUrl.pathSegments)
        val membersUrl = requests.members("org")
        assertEquals("/api/v2/organizations/org/paginated-members", membersUrl.encodedPath)
        assertEquals("0", membersUrl.queryParameter("limit"))
        assertEquals("/api/v2/organizations/org/groups", requests.groups("org").encodedPath)
        fun body(request: okhttp3.Request) = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
        val add = requests.change("chat", AclChange.User("u", true))
        assertEquals("PATCH", add.method)
        assertEquals("/api/v2/chats/chat/acl", add.url.encodedPath)
        assertEquals("""{"user_roles":{"u":"read"}}""", body(add))
        assertEquals("""{"user_roles":{"u":""}}""", body(requests.change("chat", AclChange.User("u", false))))
        assertEquals("""{"group_roles":{"g":"read"}}""", body(requests.change("chat", AclChange.Group("g", true))))
        assertEquals("""{"group_roles":{"g":""}}""", body(requests.change("chat", AclChange.Group("g", false))))
        val permissions = requests.permissions("chat", "me", "org")
        assertEquals("POST", permissions.method)
        assertEquals("/api/v2/authcheck", permissions.url.encodedPath)
        assertEquals(
            """{"checks":{"canShareChat":{"action":"share","object":{"owner_id":"me","organization_id":"org","resource_type":"chat"}}}}""",
            body(permissions),
        )
        assertEquals("/agents/chat", origin.shareLink("chat").encodedPath)
        assertEquals("https://coder.example.com/agents/chat", origin.shareLink("chat").toString())
    }

    @Test fun `share hides while the authorization is unknown and shows only for owned root chats`() {
        assertNull(chat.actions("me", false).firstOrNull { it == ChatAction.Share })
        assertTrue(ChatAction.Share in chat.actions("me", false, canShare = true))
        assertFalse(ChatAction.Share in chat.actions("me", false, canShare = false))
        assertFalse(ChatAction.Share in chat.actions("other", false, canShare = true))
        assertFalse(ChatAction.Share in chat.copy(parentId = "root").actions("me", false, canShare = true))
        // iOS keeps Share for archived root chats (ChatMenu showsShare).
        assertTrue(ChatAction.Share in chat.copy(archived = true).actions("me", false, canShare = true))
        // The share row sits between Move and the subagent toggle, as screen 08 draws.
        val options = chat.actions("me", false, canShare = true)
        assertEquals(listOf(ChatAction.Move, ChatAction.Share), options.slice(options.indexOf(ChatAction.Move) until options.indexOf(ChatAction.Share) + 1))
    }

    @Test fun `the chat record carries the shared flag`() {
        val rows = decodeChatPage("""[{"id":"c","title":"T","owner_id":"me","organization_id":"org",
            "status":"waiting","updated_at":"2026-01-01T00:00:00Z","shared":true},
            {"id":"d","title":"T2","owner_id":"me","status":"waiting","updated_at":"2026-01-01T00:00:00Z"}]""").rows
        assertTrue(rows[0].shared)
        assertFalse(rows[1].shared)
    }

    @Test fun `a fresh model loads one chat's acl and keeps failures retryable`() = runBlocking {
        val source = FakeSource(mutableMapOf("chat" to ChatAcl(
            users = listOf(ChatAclUser("u", "sam", "Sam Ortiz", "read")),
            groups = listOf(ChatAclGroup("g", "release", "Release managers", 4, "org", "read")),
        ), "other" to ChatAcl(users = listOf(ChatAclUser("u2", "lena", null, "read")))))
        val model = ChatSharingModel(chat, source) {}
        assertTrue(model.pending)
        model.load()
        assertFalse(model.pending)
        assertNull(model.failure)
        assertEquals(listOf("g"), model.groups.map { it.id })
        assertEquals(listOf("u"), model.users.map { it.id })
        assertFalse(model.isEmpty)
        // Switching chats never shows another chat's entries.
        val other = ChatSharingModel(chat.copy(id = "other"), source) {}
        other.load()
        assertEquals(listOf("u2"), other.users.map { it.id })
        assertEquals(listOf("g"), model.groups.map { it.id })
        // A load failure offers Retry and keeps the sheet empty.
        source.aclFailure = java.io.IOException("down")
        val failed = ChatSharingModel(chat, source) {}
        failed.load()
        assertEquals("down", failed.failure?.message)
        assertTrue(failed.isEmpty)
        assertTrue(failed.acl == null)
        failed.retry()
        source.aclFailure = null
        failed.load()
        assertNull(failed.failure)
        assertEquals(listOf("g"), failed.groups.map { it.id })
    }

    @Test fun `one change refetches the acl, clears the selection and refuses overlapping changes`() = runBlocking {
        val source = FakeSource(mutableMapOf("chat" to ChatAcl()))
        val model = ChatSharingModel(chat, source) {}
        model.load()
        assertEquals(1, source.refetches)
        var done = 0
        // UNDISPATCHED runs the change on this thread, so a second change
        // while it is saving is refused (ChatSharingPopover.tsx:232).
        model.change(AclChange.User("u", true), CoroutineScope(coroutineContext)) { done++ }
        assertFalse(model.mutating)
        assertEquals(1, done)
        assertEquals(listOf("chat" to AclChange.User("u", true)), source.changes)
        assertEquals(2, source.refetches)
        assertEquals(listOf("u"), model.users.map { it.id })
        assertNull(model.failure)
        model.selection = ShareOption.User(ShareMember("u2", "lena", null, "lena@example.com"))
        model.change(AclChange.User("u2", true), CoroutineScope(coroutineContext)) { done++ }
        assertEquals(2, done)
        assertNull(model.selection)
        assertEquals(listOf("u", "u2"), model.users.map { it.id })
    }

    @Test fun `a failed change reports the server message and keeps the previous list`() = runBlocking {
        val acl = ChatAcl(users = listOf(ChatAclUser("u", "sam", "Sam Ortiz", "read")))
        val source = FakeSource(mutableMapOf("chat" to acl))
        source.aclFailure = com.coder.agents.auth.HttpFailure(403, "not allowed")
        val model = ChatSharingModel(chat, source) {}
        model.load()
        // The load failed, so the sheet has no entries and Retry is offered.
        assertTrue(model.isEmpty)
        source.aclFailure = null
        model.retry()
        model.load()
        assertEquals(listOf("u"), model.users.map { it.id })
        source.aclFailure = com.coder.agents.auth.HttpFailure(403, "not allowed")
        model.change(AclChange.Group("g", true), CoroutineScope(coroutineContext)) {}
        assertEquals("not allowed", (model.failure as com.coder.agents.auth.HttpFailure).apiMessage)
        assertEquals(listOf("u"), model.users.map { it.id })
    }
}
