package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import kotlinx.coroutines.CancellationException
import okhttp3.RequestBody
import org.json.JSONObject

// What the user-or-group picker reads and writes. Members and groups load when
// it opens (UserOrGroupAutocomplete.tsx:73-78); reopening after a failure retries.
internal abstract class SharePicker {
    var selection by mutableStateOf<ShareOption?>(null)
    var directory by mutableStateOf<ShareDirectory?>(null)
        private set
    var directoryFailure by mutableStateOf<Exception?>(null)
        private set

    /** Null when there is no organization to ask. */
    protected abstract suspend fun fetchDirectory(): ShareDirectory?

    /** The ids of the users and groups that the picker leaves out. */
    protected abstract fun excluded(): Set<String>

    suspend fun loadOptions() {
        if (directory != null) return
        directoryFailure = null
        try {
            directory = fetchDirectory()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            directoryFailure = e
        }
    }

    fun options(query: String): List<ShareOption> = directory?.let { shareOptions(it, excluded(), query) }.orEmpty()
}

// The picker's options (UserOrGroupAutocomplete.tsx:80-115): groups first,
// then users, searched by a case-insensitive substring of the display or
// group name for groups and of name, username or email for users.
internal fun shareOptions(directory: ShareDirectory, excluded: Set<String>, query: String): List<ShareOption> {
    val filter = query.trim().lowercase()
    fun ShareGroup.matches() = filter.isEmpty() || "${displayName.trim()} ${name}".trim().lowercase().contains(filter)
    fun ShareMember.matches() = filter.isEmpty() || "${name.orEmpty()} $username ${email.orEmpty()}".lowercase().contains(filter)
    return (directory.groups.filter { it.matches() }.map { ShareOption.Group(it) } +
        directory.members.filter { it.matches() }.map { ShareOption.User(it) }).filter { it.id !in excluded }
}

/** The body that gives one user or group a role. An empty role removes access. */
internal fun aclChange(id: String, group: Boolean, role: String): RequestBody {
    require(validResourceId(id))
    return JSONObject().put(if (group) "group_roles" else "user_roles", JSONObject().put(id, role)).jsonBody()
}
