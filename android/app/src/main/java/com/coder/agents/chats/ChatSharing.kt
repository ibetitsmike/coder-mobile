package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.authCheck
import com.coder.agents.conversation.jsonBody
import com.coder.agents.conversation.organization
import com.coder.agents.conversation.validResourceId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

// GET /api/v2/chats/{chat}/acl: who the chat is shared with and in what role
// (ChatSharingPopover.tsx:213-216). The sheet manages one role, Read, so the
// sheet never edits a role; the wire value is kept only for tests.
internal data class ChatAclUser(
    val id: String,
    val username: String,
    val name: String?,
    val role: String,
)

internal data class ChatAclGroup(
    val id: String,
    val name: String,
    val displayName: String,
    val totalMemberCount: Int,
    val organizationId: String,
    val role: String,
)

internal data class ChatAcl(
    val users: List<ChatAclUser> = emptyList(),
    val groups: List<ChatAclGroup> = emptyList(),
)

internal fun decodeChatAcl(body: String): ChatAcl {
    val acl = JSONObject(body)
    val users = acl.optJSONArray("users")
    val groups = acl.optJSONArray("groups")
    return ChatAcl(
        users = List(users?.length() ?: 0) { users!!.getJSONObject(it).toAclUser() },
        groups = List(groups?.length() ?: 0) { groups!!.getJSONObject(it).toAclGroup() },
    )
}

private fun JSONObject.toAclUser() = ChatAclUser(
    getString("id"), getString("username"), optional("name"), optional("role").orEmpty(),
)

private fun JSONObject.toAclGroup() = ChatAclGroup(
    getString("id"), getString("name"), optional("display_name").orEmpty(),
    optInt("total_member_count"), optional("organization_id").orEmpty(), optional("role").orEmpty(),
)

// The picker's directory (UserOrGroupAutocomplete.tsx:65-78): the
// organization's members with user data and its groups.
internal data class ShareMember(
    val id: String,
    val username: String,
    val name: String?,
    val email: String?,
)

internal data class ShareGroup(
    val id: String,
    val name: String,
    val displayName: String,
    val totalMemberCount: Int,
    val organizationId: String,
)

internal data class ShareDirectory(
    val members: List<ShareMember>,
    val groups: List<ShareGroup>,
)

internal fun decodeShareDirectory(members: String, groups: String): ShareDirectory {
    val rows = JSONObject(members).getJSONArray("members")
    val people = List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        ShareMember(row.getString("user_id"), row.getString("username"), row.optional("name"), row.optional("email"))
    }
    val circles = JSONArray(groups)
    return ShareDirectory(
        members = people,
        groups = List(circles.length()) { index ->
            val row = circles.getJSONObject(index)
            ShareGroup(row.getString("id"), row.getString("name"), row.optional("display_name").orEmpty(),
                row.optInt("total_member_count"), row.optional("organization_id").orEmpty())
        },
    )
}

internal sealed interface ShareOption {
    val id: String
    val title: String
    data class Group(val group: ShareGroup) : ShareOption {
        override val id = group.id
        override val title = group.displayName.ifBlank { group.name }
    }
    data class User(val member: ShareMember) : ShareOption {
        override val id = member.id
        override val title = member.username
    }
}

// The picker's options (UserOrGroupAutocomplete.tsx:80-115): groups first,
// then users, searched by a case-insensitive substring of the display or
// group name for groups and of name, username or email for users, without
// the ACL entries or the current user.
internal fun shareOptions(
    directory: ShareDirectory,
    acl: ChatAcl,
    userId: String,
    query: String,
): List<ShareOption> {
    val filter = query.trim().lowercase()
    val excluded = buildSet {
        if (userId.isNotBlank()) add(userId)
        acl.users.forEach { add(it.id) }
        acl.groups.forEach { add(it.id) }
    }
    fun ShareGroup.matches() = filter.isEmpty() || "${displayName.trim()} ${name}".trim().lowercase().contains(filter)
    fun ShareMember.matches() = filter.isEmpty() || "${name.orEmpty()} $username ${email.orEmpty()}".lowercase().contains(filter)
    return (directory.groups.filter { it.matches() }.map { ShareOption.Group(it) } +
        directory.members.filter { it.matches() }.map { ShareOption.User(it) }).filter { it.id !in excluded }
}

internal sealed interface AclChange {
    val id: String
    val read: Boolean
    data class User(override val id: String, override val read: Boolean) : AclChange
    data class Group(override val id: String, override val read: Boolean) : AclChange
}

internal class ChatSharingRequests(private val origin: HttpUrl) {
    fun acl(chatId: String): HttpUrl {
        require(validResourceId(chatId))
        return origin.resolve("/api/v2/chats")!!.newBuilder().addPathSegment(chatId).addPathSegment("acl").build()
    }

    fun members(organization: String): HttpUrl =
        origin.organization(organization).addPathSegments("paginated-members").addQueryParameter("limit", "0").build()

    fun groups(organization: String): HttpUrl =
        origin.organization(organization).addPathSegment("groups").build()

    // canShareChat (ChatTopBar.tsx:133-147): only the owner asks, so the
    // owner in the object is the current user.
    fun permissions(chatId: String, owner: String, organization: String): Request {
        require(validResourceId(chatId))
        val resource = JSONObject().put("resource_type", "chat").put("owner_id", owner).put("organization_id", organization)
        val checks = JSONObject().put("canShareChat", JSONObject().put("object", resource).put("action", "share"))
        return origin.authCheck(checks)
    }

    // PATCH /api/v2/chats/{chat}/acl with one principal; an empty role
    // removes access (ChatSharingPopover.tsx:244-309).
    fun change(chatId: String, change: AclChange): Request {
        require(validResourceId(chatId) && validResourceId(change.id))
        val roles = JSONObject().put(change.id, if (change.read) "read" else "")
        val body = when (change) {
            is AclChange.User -> JSONObject().put("user_roles", roles)
            is AclChange.Group -> JSONObject().put("group_roles", roles)
        }
        return Request.Builder().url(acl(chatId)).patch(body.jsonBody()).build()
    }
}

// {origin}/agents/{chatId} (ChatSharingPopover.tsx:167-181): the absolute
// link that opens the chat in a browser.
internal fun HttpUrl.shareLink(chatId: String): HttpUrl {
    require(validResourceId(chatId))
    return resolve("agents")!!.newBuilder().addPathSegment(chatId).build()
}

// One sheet instance per open chat. A fresh model every open means stale
// selections and errors never carry over (ChatSharingPopover.tsx:84-93),
// and keying by the chat id keeps another chat's entries from showing.
internal class ChatSharingModel(
    val chat: ChatSummary,
    private val source: ChatSource,
    private val expired: () -> Unit,
) {
    var acl by mutableStateOf<ChatAcl?>(null)
        private set
    var loading by mutableStateOf(true)
        private set
    // The ACL load error or the last change's error. Only a load offers Retry.
    var failure by mutableStateOf<Exception?>(null)
        private set
    var mutating by mutableStateOf(false)
        private set
    var selection by mutableStateOf<ShareOption?>(null)
    var copied by mutableStateOf(false)
        private set
    var directory by mutableStateOf<ShareDirectory?>(null)
        private set
    var directoryFailure by mutableStateOf<Exception?>(null)
        private set
    var attempt by mutableIntStateOf(0)

    // Groups first, then the users without the current user (:239-241).
    val groups: List<ChatAclGroup> get() = acl?.groups.orEmpty()
    val users: List<ChatAclUser> get() = (acl?.users.orEmpty()).filter { it.id != source.userId }
    val isEmpty: Boolean get() = groups.isEmpty() && users.isEmpty()
    val canAdd: Boolean get() = selection != null && !mutating
    // The retryable state: the first ACL load has not answered yet.
    val pending: Boolean get() = loading && acl == null && failure == null

    fun retry() {
        loading = true
        failure = null
        attempt++
    }

    suspend fun load() {
        try {
            acl = source.chatAcl(chat.id)
            if (!mutating) failure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            expired()
            return
        } catch (e: Exception) {
            failure = e
        }
        loading = false
    }

    fun markCopied() {
        copied = true
    }

    // The label switches back on the next interaction (ChatSharingPopover.tsx:167-181).
    fun resetCopied() {
        copied = false
    }

    fun link(): HttpUrl = source.origin.shareLink(chat.id)

    // Members and groups load when the picker opens
    // (UserOrGroupAutocomplete.tsx:73-78); reopening after a failure retries.
    suspend fun loadOptions() {
        val organization = chat.organizationId ?: return
        if (directory != null) return
        directoryFailure = null
        try {
            directory = source.shareDirectory(organization)
            directoryFailure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            expired()
        } catch (e: Exception) {
            directoryFailure = e
        }
    }

    fun options(query: String): List<ShareOption> {
        val current = directory ?: return emptyList()
        return shareOptions(current, acl ?: ChatAcl(), source.userId, query)
    }

    // One change at a time; the list changes only after the refetch that
    // follows a successful change (ChatSharingPopover.tsx:232-245).
    fun change(edit: AclChange, scope: CoroutineScope, done: () -> Unit) {
        if (mutating) return
        mutating = true
        failure = null
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            withContext(NonCancellable) {
                try {
                    source.changeAcl(chat.id, edit)
                    acl = source.chatAcl(chat.id)
                    mutating = false
                    selection = null
                    done()
                } catch (e: SessionExpired) {
                    mutating = false
                    expired()
                } catch (e: CancellationException) {
                    mutating = false
                } catch (e: Exception) {
                    mutating = false
                    failure = e
                }
            }
        }
    }
}

internal suspend fun Session.chatAcl(chatId: String): ChatAcl = withContext(Dispatchers.Default) {
    decodeChatAcl(get(ChatSharingRequests(account.origin).acl(chatId)))
}

internal suspend fun Session.changeAcl(chatId: String, change: AclChange) {
    request(ChatSharingRequests(account.origin).change(chatId, change))
}

internal suspend fun Session.shareDirectory(organization: String): ShareDirectory {
    val requests = ChatSharingRequests(account.origin)
    return coroutineScope {
        val people = async { get(requests.members(organization)) }
        val circles = async { get(requests.groups(organization)) }
        withContext(Dispatchers.Default) { decodeShareDirectory(people.await(), circles.await()) }
    }
}

internal suspend fun Session.shareAllowed(chat: ChatSummary): Boolean {
    val requests = ChatSharingRequests(account.origin)
    val organization = requireNotNull(chat.organizationId)
    return JSONObject(request(requests.permissions(chat.id, account.id, organization)))
        .optBoolean("canShareChat")
}
