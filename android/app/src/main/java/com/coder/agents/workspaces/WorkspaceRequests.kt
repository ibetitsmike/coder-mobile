package com.coder.agents.workspaces

import com.coder.agents.auth.optionalRequest
import com.coder.agents.conversation.NewChatRequests
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.optional
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

private const val workspacePageSize = 25
private const val maxWorkspaceChatIds = 25

internal class WorkspaceRequests(private val origin: HttpUrl) {
    private val templatesUrl = origin.resolve("/api/v2/templates")!!
    private val entitlementsUrl = origin.resolve("/api/v2/entitlements")!!

    fun templates(): Request = Request.Builder().url(templatesUrl).build()

    // permissions.json viewDeploymentConfig: deployment_config read, the gate
    // that decides whether the owner filter may offer everyone.
    fun viewDeploymentConfig(): Request = origin.authCheck(JSONObject().put("viewDeploymentConfig",
        JSONObject().put("object", JSONObject().put("resource_type", "deployment_config")).put("action", "read")))

    suspend fun choices(send: suspend (Request) -> String): WorkspaceFilterChoices = coroutineScope {
        val templates = async { optionalRequest { decodeWorkspaceTemplates(send(templates())) } }
        val dormant = async { optionalRequest { dormantFilterVisible(send(Request.Builder().url(entitlementsUrl).build())) } }
        val everyone = async { optionalRequest { JSONObject(send(viewDeploymentConfig())).optBoolean("viewDeploymentConfig") } }
        WorkspaceFilterChoices(templates.await(), dormant.await(), everyone.await())
    }

    fun page(query: String, offset: Int): HttpUrl {
        require(offset >= 0)
        val url = origin.resolve("/api/v2/workspaces")!!.newBuilder()
        if (query.isNotEmpty()) url.addQueryParameter("q", query)
        return url.addQueryParameter("limit", workspacePageSize.toString())
            .addQueryParameter("offset", offset.toString()).build()
    }

    fun chats(ids: List<String>): HttpUrl {
        require(ids.size in 1..maxWorkspaceChatIds && ids.all(::validWorkspaceId))
        return origin.resolve("/api/v2/chats/by-workspace")!!.newBuilder()
            .addQueryParameter("workspace_ids", ids.joinToString(",")).build()
    }

    fun feed(query: WorkspaceQuery, saved: SavedWorkspaces? = null, send: suspend (Request) -> String): WorkspaceFeed {
        val own = query == WorkspaceQuery()
        return WorkspaceFeed(
            saved = { if (own) saved?.load() else null },
            links = { ids -> links(ids, send) },
            fetch = { offset -> load(query, offset, send, onBody = {
                if (own && offset == 0) saved?.save(it)
            }) },
        )
    }

    suspend fun load(query: WorkspaceQuery, offset: Int, send: suspend (Request) -> String,
        onBody: suspend (String) -> Unit = {}): WorkspacePage = withContext(Dispatchers.Default) {
        val body = send(Request.Builder().url(page(query.value, offset)).build())
        onBody(body)
        decodeWorkspacePage(body)
    }

    suspend fun links(ids: List<String>, send: suspend (Request) -> String): Map<String, String>? =
        withContext(Dispatchers.Default) {
            if (ids.isEmpty()) return@withContext emptyMap()
            val allowed = optionalRequest { JSONObject(send(NewChatRequests(origin).permissions())).opt("createChat") }
            if (allowed != true) return@withContext null
            buildMap {
                for (batch in ids.chunked(maxWorkspaceChatIds)) {
                    val links = optionalRequest {
                        val request = Request.Builder().url(chats(batch)).build()
                        decodeWorkspaceChats(send(request), batch)
                    }
                    if (links != null) putAll(links)
                }
            }
        }
}

internal fun decodeWorkspaceChats(body: String, ids: List<String>): Map<String, String> {
    val links = JSONObject(body)
    return buildMap {
        for (id in ids) {
            val chat = links.opt(id) as? String ?: continue
            if (validWorkspaceId(id) && validWorkspaceId(chat)) put(id, chat)
        }
    }
}

// A template of the filter sheet, by its token `name` and its labels.
internal data class WorkspaceFilterTemplate(
    val name: String,
    val label: String,
    val organization: String,
    val organizationLabel: String,
)

// What the sheet needs beyond the query. A null value has not loaded.
internal data class WorkspaceFilterChoices(
    val templates: List<WorkspaceFilterTemplate>? = null,
    val dormant: Boolean? = null,
    val everyone: Boolean? = null,
) {
    val complete get() = templates != null && dormant != null && everyone != null
    val organizations = templates.orEmpty().map { it.organization to it.organizationLabel }.distinctBy { it.first }

    fun or(old: WorkspaceFilterChoices) = WorkspaceFilterChoices(
        templates ?: old.templates, dormant ?: old.dormant, everyone ?: old.everyone)
}

internal fun decodeWorkspaceTemplates(body: String): List<WorkspaceFilterTemplate> {
    val rows = JSONArray(body)
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        val name = row.getString("name")
        WorkspaceFilterTemplate(
            name = name,
            label = row.optional("display_name")?.takeIf { it.isNotBlank() } ?: name,
            organization = row.getString("organization_name"),
            organizationLabel = row.optional("organization_display_name")?.takeIf { it.isNotBlank() }
                ?: row.getString("organization_name"),
        )
    }.filter { it.name.isNotBlank() }
}

// WorkspacesFilter.tsx:48-49 gates the Dormant option on the feature's
// `enabled` flag alone, not on the license checks featureVisible adds.
internal fun dormantFilterVisible(body: String) = JSONObject(body).optJSONObject("features")
    ?.optJSONObject("advanced_template_scheduling")?.optBoolean("enabled") == true
