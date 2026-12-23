package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import java.text.Collator
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal const val PROJECT_ROLE_USE = "use"
internal const val PROJECT_ROLE_ADMIN = "admin"
internal val projectRoles = listOf(PROJECT_ROLE_USE, PROJECT_ROLE_ADMIN)

// One row of a project's access list (projectAccess.ts). The owner has no
// role: the ACL never lists them and they can always manage access.
internal data class ProjectAccessEntry(
    val id: String,
    val name: String,
    val username: String? = null,
    val group: ShareGroup? = null,
    val role: String? = null,
    val avatarUrl: String? = null,
) {
    // The organization's Everyone group, which reaches every member.
    val isEveryone get() = group != null && group.id == group.organizationId
}

// buildAccessEntries (projectAccess.ts): the owner, then users, then groups,
// each sorted by name, because the API returns them in no stable order.
internal fun decodeProjectAccess(body: String): List<ProjectAccessEntry> {
    val acl = JSONObject(body)
    fun user(row: JSONObject, role: String?): ProjectAccessEntry {
        val username = row.getString("username")
        val name = row.optional("name")?.ifEmpty { null }
        return ProjectAccessEntry(row.getString("id"), name ?: username, username.takeIf { name != null }, role = role,
            avatarUrl = row.optional("avatar_url"))
    }
    val users = acl.optJSONArray("users").rows { user(it, it.optString("role")) }
    val groups = acl.optJSONArray("groups").rows {
        val group = it.toShareGroup()
        ProjectAccessEntry(group.id, group.displayName.ifEmpty { group.name }, group = group, role = it.optString("role"),
            avatarUrl = group.avatarUrl)
    }
    val collator = Collator.getInstance(Locale.US).apply { strength = Collator.PRIMARY }
    val order = compareBy<ProjectAccessEntry, String>(collator) { it.name }.thenBy { it.id }
    return listOf(user(acl.getJSONObject("owner"), null)) + users.sortedWith(order) + groups.sortedWith(order)
}

// /api/experimental/organizations/{org}/chats/projects/{id}/acl
// (api.ts:3440-3456). The empty role removes access.
internal class ProjectAccessRequests(origin: HttpUrl, project: ChatProject) {
    val url = origin.projectUrl(project).newBuilder().addPathSegment("acl").build()

    fun change(id: String, group: Boolean, role: String): Request {
        require(validResourceId(id))
        val roles = JSONObject().put(if (group) "group_roles" else "user_roles", JSONObject().put(id, role))
        return Request.Builder().url(url).patch(roles.jsonBody()).build()
    }
}

internal interface ProjectAccessSource : ShareDirectorySource {
    suspend fun projectAccess(project: ChatProject): List<ProjectAccessEntry>
    // The empty role removes access.
    suspend fun changeProjectAccess(project: ChatProject, id: String, group: Boolean, role: String)
}

// "Manage access" and "View access" (ProjectAccessDialog.tsx).
internal class ProjectAccessModel(
    private val source: ProjectAccessSource,
    val project: ChatProject,
    // Refreshes the project list: a change moves its member counts and can
    // revoke the viewer's own permissions.
    private val onChanged: () -> Unit = {},
) : SharePicker {
    // Null while nothing loaded yet; a failed refresh keeps the last list.
    var entries by mutableStateOf<List<ProjectAccessEntry>?>(null)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var changeError by mutableStateOf<Exception?>(null)
        private set
    // The user or group whose change is saving, including one being added.
    var pending by mutableStateOf<String?>(null)
        private set
    override var selection by mutableStateOf<ShareOption?>(null)
    var newRole by mutableStateOf(PROJECT_ROLE_USE)
    override var directory by mutableStateOf<ShareDirectory?>(null)
        private set
    override var directoryFailure by mutableStateOf<Exception?>(null)
        private set
    private var loads = 0

    val canManage get() = project.share
    val canAdd get() = canManage && selection != null && pending == null

    // The ACL routes answer 403 when the deployment turned chat sharing off.
    val sharingDisabled get() = (failure as? HttpFailure)?.status == 403

    fun isEditable(entry: ProjectAccessEntry) = canManage && entry.role != null && entry.id != source.userId

    suspend fun load() {
        val load = ++loads
        // A refresh must not bring back a row that disabled sharing hides.
        if (!sharingDisabled) failure = null
        try {
            val loaded = source.projectAccess(project)
            if (load == loads) {
                entries = loaded
                failure = null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (load == loads) {
                failure = e
                if (sharingDisabled) entries = null
            }
        }
    }

    override suspend fun loadOptions() {
        val organization = project.organization ?: return
        if (directory != null) return
        directoryFailure = null
        try {
            directory = source.shareDirectory(organization)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            directoryFailure = e
        }
    }

    override fun options(query: String): List<ShareOption> {
        val listed = entries.orEmpty().map { it.id }.toSet()
        return directory?.let { shareOptions(it, ChatAcl(), source.userId, query) }.orEmpty().filter { it.id !in listed }
    }

    suspend fun add() {
        val target = selection ?: return
        if (!canAdd) return
        // Keep a selection the user changed while this add saved.
        if (change(target.id, target is ShareOption.Group, newRole) && selection == target) {
            selection = null
            newRole = PROJECT_ROLE_USE
        }
    }

    suspend fun setRole(entry: ProjectAccessEntry, role: String) {
        if (isEditable(entry) && entry.role != role) change(entry.id, entry.group != null, role)
    }

    suspend fun remove(entry: ProjectAccessEntry) {
        if (isEditable(entry)) change(entry.id, entry.group != null, "")
    }

    // One change at a time. Leaving the page does not stop one that was sent,
    // and the lists refresh even after a failure, which may have applied.
    private suspend fun change(id: String, group: Boolean, role: String): Boolean {
        if (pending != null) return false
        pending = id
        changeError = null
        return withContext(NonCancellable) {
            val saved = try {
                source.changeProjectAccess(project, id, group, role)
                true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                changeError = e
                false
            }
            onChanged()
            load()
            pending = null
            saved
        }
    }
}
