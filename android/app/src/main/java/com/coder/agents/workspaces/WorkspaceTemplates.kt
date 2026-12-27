package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.wire.authCheck
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

// The templates the user can create a workspace from (WorkspacesPage.tsx:73-95):
// those of the organizations where they may create one of their own.
internal class WorkspaceTemplates(
    private val origin: HttpUrl,
    private val userId: String,
    private val read: (String) -> String? = { null },
    private val save: (String, String?) -> Unit = { _, _ -> },
    private val decoding: CoroutineDispatcher = Dispatchers.Default,
    private val send: suspend (Request) -> String,
) {
    var all by mutableStateOf<List<CreatableTemplate>?>(null)
        private set
    var denied by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    private var remembered by mutableStateOf(read(key) == "true")

    val creates: Boolean
        get() = all?.isNotEmpty() ?: remembered

    suspend fun refresh() {
        try {
            val templates = withContext(decoding) {
                val rows = JSONArray(send(WorkspaceRequests(origin).templates()))
                List(rows.length()) { decodeTemplate(rows.getJSONObject(it)) }
            }
            if (templates.isNotEmpty()) {
                val checks = JSONObject()
                for (organization in templates.map { it.organization }.distinct()) {
                    val resource = JSONObject().put("resource_type", "workspace")
                        .put("owner_id", userId).put("organization_id", organization)
                    checks.put(organization, JSONObject().put("object", resource).put("action", "create"))
                }
                val allowed = withContext(decoding) {
                    val answer = JSONObject(send(origin.authCheck(checks)))
                    templates.filter { answer.optBoolean(it.organization) }.sortedByDescending { it.developers }
                }
                all = allowed
                denied = allowed.isEmpty()
            } else {
                all = emptyList()
                denied = false
            }
            val answer = all?.isNotEmpty() == true
            remembered = answer
            save(key, answer.toString())
            failure = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
        }
    }

    fun of(organization: String?): List<CreatableTemplate>? = all?.let { templates ->
        organization?.let { id -> templates.filter { it.organization == id } } ?: templates
    }

    fun offers(organization: String?): Boolean = !of(organization).isNullOrEmpty()

    fun forget() {
        remembered = false
        save(key, null)
    }

    private companion object {
        const val key = "workspaces.creates"
    }
}

internal fun CreatableTemplate.matches(query: String): Boolean {
    val sought = query.trim()
    return sought.isEmpty() || title.contains(sought, ignoreCase = true) ||
        name.contains(sought, ignoreCase = true)
}
