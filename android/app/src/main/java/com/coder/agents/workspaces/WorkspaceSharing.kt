package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.ChatAcl
import com.coder.agents.chats.ShareDirectory
import com.coder.agents.chats.ShareMember
import com.coder.agents.chats.ShareOption
import com.coder.agents.chats.SharePicker
import com.coder.agents.chats.rows
import com.coder.agents.chats.shareOptions
import com.coder.agents.chats.toShareGroup
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import com.coder.agents.wire.organization
import com.coder.agents.wire.validResourceId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal const val WORKSPACE_ROLE_USE = "use"
internal const val WORKSPACE_ROLE_ADMIN = "admin"
internal val workspaceRoles = listOf(WORKSPACE_ROLE_USE, WORKSPACE_ROLE_ADMIN)

// What the viewer may do with a workspace's sharing (DECISIONS P23).
internal enum class SharingAccess { Manage, View }

// A user or group with access to a workspace.
internal data class WorkspaceShare(val target: ShareOption, val role: String)

// GET /api/v2/workspaces/{workspace}/acl, whose groups are under "group".
// Groups come first, like in WorkspaceSharingForm.tsx.
internal fun decodeWorkspaceShares(body: String): List<WorkspaceShare> {
    val acl = JSONObject(body)
    return acl.optJSONArray("group").rows { WorkspaceShare(ShareOption.Group(it.toShareGroup()), it.optString("role")) } +
        acl.optJSONArray("users").rows {
            WorkspaceShare(ShareOption.User(ShareMember(it.getString("id"), it.getString("username"), it.optional("name"), null,
                it.optional("avatar_url"))),
                it.optString("role"))
        }
}

internal class WorkspaceSharingRequests(private val origin: HttpUrl) {
    fun settings(organization: String): HttpUrl =
        origin.organization(organization).addPathSegments("settings/workspace-sharing").build()

    fun acl(workspaceId: String): HttpUrl {
        require(validWorkspaceId(workspaceId))
        return origin.resolve("/api/v2/workspaces")!!.newBuilder().addPathSegment(workspaceId).addPathSegment("acl").build()
    }

    // The empty role removes access.
    fun change(workspaceId: String, target: ShareOption, role: String): Request {
        require(validResourceId(target.id))
        val key = if (target is ShareOption.Group) "group_roles" else "user_roles"
        return Request.Builder().url(acl(workspaceId))
            .patch(JSONObject().put(key, JSONObject().put(target.id, role)).jsonBody()).build()
    }
}

// "Workspace sharing" (ShareButton.tsx, WorkspaceSharingForm.tsx,
// useWorkspaceSharing.ts). Each open starts a new model.
internal class WorkspaceSharingModel(
    private val builds: WorkspaceBuilds,
    private val workspaceId: String,
    private val organization: String,
    val canManage: Boolean,
) : SharePicker {
    // A saved change. An empty role is a removal.
    class Change(val target: ShareOption, val role: String, val added: Boolean)

    // Null until the organization's setting loaded.
    var allowed by mutableStateOf<Boolean?>(null)
        private set
    // Null while nothing loaded yet; a failed refresh keeps the last list.
    var shares by mutableStateOf<List<WorkspaceShare>?>(null)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var changeError by mutableStateOf<Exception?>(null)
        private set
    // The user or group whose change is saving, including one being added.
    var pending by mutableStateOf<String?>(null)
        private set
    var changed by mutableStateOf<Change?>(null)
        private set
    // A removed user or group keeps its access until the workspace restarts.
    // Any later add clears this (DECISIONS P23).
    var needsRestart by mutableStateOf(false)
        private set
    override var selection by mutableStateOf<ShareOption?>(null)
    var newRole by mutableStateOf(WORKSPACE_ROLE_USE)
    override var directory by mutableStateOf<ShareDirectory?>(null)
        private set
    override var directoryFailure by mutableStateOf<Exception?>(null)
        private set
    private var loads = 0

    val canAdd get() = canManage && selection != null && pending == null && shares != null

    suspend fun load() {
        val load = ++loads
        failure = null
        try {
            if (allowed == null) allowed = builds.sharingAllowed(organization)
            if (allowed == false) return
            val loaded = builds.shares(workspaceId)
            if (load == loads) shares = loaded
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (load == loads) failure = e
        }
    }

    override suspend fun loadOptions() {
        if (directory != null) return
        directoryFailure = null
        try {
            directory = builds.shareDirectory(organization)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            directoryFailure = e
        }
    }

    // Unlike a chat's picker, this one offers the current user
    // (AddWorkspaceUserOrGroup.tsx:35-37).
    override fun options(query: String): List<ShareOption> {
        val listed = shares.orEmpty().map { it.target.id }.toSet()
        return directory?.let { shareOptions(it, ChatAcl(), "", query) }.orEmpty().filter { it.id !in listed }
    }

    suspend fun add() {
        val target = selection ?: return
        if (!canAdd || !change(target, newRole, added = true)) return
        needsRestart = false
        // Keep a selection the user changed while this add saved.
        if (selection == target) {
            selection = null
            newRole = WORKSPACE_ROLE_USE
        }
    }

    suspend fun setRole(share: WorkspaceShare, role: String) {
        if (share.role != role) change(share.target, role)
    }

    suspend fun remove(share: WorkspaceShare) {
        if (change(share.target, "")) needsRestart = true
    }

    // One change at a time. Closing the sheet does not stop one that was sent,
    // and the list refreshes even after a failure, which may have applied.
    private suspend fun change(target: ShareOption, role: String, added: Boolean = false): Boolean {
        if (!canManage || pending != null) return false
        pending = target.id
        changeError = null
        return withContext(NonCancellable) {
            val saved = try {
                builds.changeShare(workspaceId, target, role)
                true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                changeError = e
                false
            }
            if (saved) shares = shares.orEmpty().withRole(target, role)
            load()
            if (saved) changed = Change(target, role, added)
            pending = null
            saved
        }
    }
}

// The list a saved change leads to, in case the refresh after it fails.
private fun List<WorkspaceShare>.withRole(target: ShareOption, role: String) = when {
    role.isEmpty() -> filter { it.target.id != target.id }
    any { it.target.id == target.id } -> map { if (it.target.id == target.id) it.copy(role = role) else it }
    else -> this + WorkspaceShare(target, role)
}
