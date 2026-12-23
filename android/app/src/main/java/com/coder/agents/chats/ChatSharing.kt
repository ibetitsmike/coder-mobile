package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import com.coder.agents.wire.organization
import com.coder.agents.wire.validResourceId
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

// GET /api/v2/chats/{chat}/acl: who the chat is shared with
// (ChatSharingPopover.tsx:213-216). Read is the only role.
internal data class ChatAcl(
    val users: List<ShareMember> = emptyList(),
    val groups: List<ShareGroup> = emptyList(),
)

internal fun decodeChatAcl(body: String): ChatAcl {
    val acl = JSONObject(body)
    return ChatAcl(
        users = acl.optJSONArray("users").rows { ShareMember(it.getString("id"), it.getString("username"), it.optional("name"), null, it.optional("avatar_url")) },
        groups = acl.optJSONArray("groups").rows { it.toShareGroup() },
    )
}

internal fun <T> JSONArray?.rows(decode: (JSONObject) -> T): List<T> =
    if (this == null) emptyList() else List(length()) { decode(getJSONObject(it)) }

internal fun JSONObject.toShareGroup() = ShareGroup(getString("id"), getString("name"),
    optional("display_name").orEmpty(), optInt("total_member_count"), optional("organization_id").orEmpty(), optional("avatar_url"))

// The picker's directory (UserOrGroupAutocomplete.tsx:65-78): the
// organization's members with user data and its groups.
internal data class ShareMember(
    val id: String,
    val username: String,
    val name: String?,
    val email: String?,
    val avatarUrl: String? = null,
)

internal data class ShareGroup(
    val id: String,
    val name: String,
    val displayName: String,
    val totalMemberCount: Int,
    val organizationId: String,
    val avatarUrl: String? = null,
)

internal data class ShareDirectory(
    val members: List<ShareMember>,
    val groups: List<ShareGroup>,
)

internal fun decodeShareDirectory(members: String, groups: String) = ShareDirectory(
    members = JSONObject(members).getJSONArray("members").rows {
        ShareMember(it.getString("user_id"), it.getString("username"), it.optional("name"), it.optional("email"), it.optional("avatar_url"))
    },
    groups = JSONArray(groups).rows { it.toShareGroup() },
)

internal sealed interface ShareOption {
    val id: String
    val title: String
    val avatarUrl: String?
    data class Group(val group: ShareGroup) : ShareOption {
        override val id = group.id
        override val title = group.displayName.ifBlank { group.name }
        override val avatarUrl get() = group.avatarUrl
    }
    data class User(val member: ShareMember) : ShareOption {
        override val id = member.id
        override val title = member.username
        override val avatarUrl get() = member.avatarUrl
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
    fun permissions(owner: String, organization: String): Request {
        val resource = JSONObject().put("resource_type", "chat").put("owner_id", owner).put("organization_id", organization)
        val checks = JSONObject().put("canShareChat", JSONObject().put("object", resource).put("action", "share"))
        return origin.authCheck(checks)
    }

    // PATCH /api/v2/chats/{chat}/acl with one principal; an empty role
    // removes access (ChatSharingPopover.tsx:244-309).
    fun change(chatId: String, target: ShareOption, read: Boolean): Request {
        require(validResourceId(target.id))
        val key = if (target is ShareOption.Group) "group_roles" else "user_roles"
        val body = JSONObject().put(key, JSONObject().put(target.id, if (read) "read" else ""))
        return Request.Builder().url(acl(chatId)).patch(body.jsonBody()).build()
    }
}

// {origin}/agents/{chatId} (ChatSharingPopover.tsx:167-181): the absolute
// link that opens the chat in a browser.
internal fun HttpUrl.shareLink(chatId: String): HttpUrl {
    require(validResourceId(chatId))
    return resolve("/agents")!!.newBuilder().addPathSegment(chatId).build()
}

// What the user-or-group picker reads and writes.
internal interface SharePicker {
    var selection: ShareOption?
    val directory: ShareDirectory?
    val directoryFailure: Exception?
    suspend fun loadOptions()
    fun options(query: String): List<ShareOption>
}

// The members and groups the share pickers offer.
internal interface ShareDirectorySource {
    val userId: String
    suspend fun shareDirectory(organization: String): ShareDirectory
}

internal interface ChatSharingSource : ShareDirectorySource {
    // The deployment's web origin, for the share link ({origin}/agents/{chatId}).
    val origin: HttpUrl
    suspend fun chatAcl(chatId: String): ChatAcl
    suspend fun changeAcl(chatId: String, target: ShareOption, read: Boolean)
}

// One sheet instance per open chat. A fresh model every open means stale
// selections and errors never carry over (ChatSharingPopover.tsx:84-93),
// and keying by the chat id keeps another chat's entries from showing.
internal class ChatSharingModel(
    val chat: ChatSummary,
    private val source: ChatSharingSource,
) : SharePicker {
    var acl by mutableStateOf<ChatAcl?>(null)
        private set
    // The ACL load error or the last change's error. Only a load offers Retry.
    var failure by mutableStateOf<Exception?>(null)
        private set
    var mutating by mutableStateOf(false)
        private set
    override var selection by mutableStateOf<ShareOption?>(null)
    var copied by mutableStateOf(false)
        private set
    override var directory by mutableStateOf<ShareDirectory?>(null)
        private set
    override var directoryFailure by mutableStateOf<Exception?>(null)
        private set
    var attempt by mutableIntStateOf(0)

    // Groups first, then the users without the current user (:239-241).
    val groups: List<ShareGroup> get() = acl?.groups.orEmpty()
    val users: List<ShareMember> get() = (acl?.users.orEmpty()).filter { it.id != source.userId }
    val isEmpty: Boolean get() = groups.isEmpty() && users.isEmpty()
    // A change waits for the list, so an older load cannot replace a newer one.
    val canAdd: Boolean get() = selection != null && !mutating && acl != null
    val pending: Boolean get() = acl == null && failure == null

    fun retry() {
        failure = null
        attempt++
    }

    suspend fun load() {
        try {
            acl = source.chatAcl(chat.id)
            failure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
        }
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
    override suspend fun loadOptions() {
        val organization = chat.organizationId ?: return
        if (directory != null) return
        directoryFailure = null
        try {
            directory = source.shareDirectory(organization)
            directoryFailure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            directoryFailure = e
        }
    }

    override fun options(query: String): List<ShareOption> {
        val current = directory ?: return emptyList()
        return shareOptions(current, acl ?: ChatAcl(), source.userId, query)
    }

    // One change at a time; the list changes only after the refetch that
    // follows a successful change (ChatSharingPopover.tsx:232-245). Closing the
    // sheet does not stop a change that was already sent.
    fun change(target: ShareOption, read: Boolean, scope: CoroutineScope, done: () -> Unit) {
        if (mutating || acl == null) return
        mutating = true
        failure = null
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            withContext(NonCancellable) {
                try {
                    source.changeAcl(chat.id, target, read)
                    selection = null
                    done()
                    // The old list is wrong now, so a failed refetch drops it
                    // and leaves the sheet to Retry.
                    val fresh = runCatching { source.chatAcl(chat.id) }
                    acl = fresh.getOrNull()
                    fresh.getOrThrow()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    failure = e
                } finally {
                    mutating = false
                }
            }
        }
    }
}

internal suspend fun Session.chatAcl(chatId: String): ChatAcl = withContext(Dispatchers.Default) {
    decodeChatAcl(get(ChatSharingRequests(account.origin).acl(chatId)))
}

internal suspend fun Session.changeAcl(chatId: String, target: ShareOption, read: Boolean) {
    request(ChatSharingRequests(account.origin).change(chatId, target, read))
}

internal suspend fun Session.shareDirectory(organization: String): ShareDirectory =
    loadShareDirectory(account.origin, organization, ::get)

internal suspend fun loadShareDirectory(origin: HttpUrl, organization: String, get: suspend (HttpUrl) -> String): ShareDirectory {
    val requests = ChatSharingRequests(origin)
    return coroutineScope {
        val people = async { get(requests.members(organization)) }
        val circles = async { get(requests.groups(organization)) }
        withContext(Dispatchers.Default) { decodeShareDirectory(people.await(), circles.await()) }
    }
}

internal suspend fun Session.shareAllowed(chat: ChatSummary): Boolean {
    val requests = ChatSharingRequests(account.origin)
    val organization = requireNotNull(chat.organizationId)
    return JSONObject(request(requests.permissions(account.id, organization)))
        .optBoolean("canShareChat")
}
