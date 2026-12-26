package com.coder.agents.conversation

import com.coder.agents.wire.Organization
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.featureVisible
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import com.coder.agents.wire.organization
import com.coder.agents.wire.validResourceId
import com.coder.agents.workspaces.templateLoaded
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

internal data class ChatWorkspace(val id: String, val name: String, val organization: String, val connected: Boolean = false,
    val bound: BoundWorkspace? = null)
internal data class ModelOverride(val model: String? = null, val effort: String? = null)

internal fun decodeWorkspaces(body: String): List<ChatWorkspace> {
    val rows = JSONObject(body).getJSONArray("workspaces")
    // A chat cannot use a workspace whose template the user cannot read.
    return List(rows.length()) { rows.getJSONObject(it) }.filter { it.templateLoaded }.map(::decodeChatWorkspace).filter { validResourceId(it.id) }.distinctBy { it.id }
}

internal fun decodeChatWorkspace(row: JSONObject): ChatWorkspace {
    val bound = BoundWorkspace.decode(row)
    return ChatWorkspace(row.getString("id"), row.getString("name"), row.getString("organization_id"), bound.connectedRoot, bound)
}

internal fun multipleOrganizations(body: String) = featureVisible(body, "multiple_organizations")

internal fun rootOverride(body: String): ModelOverride {
    val settings = JSONObject(body)
    if (!settings.getBoolean("enabled")) return ModelOverride()
    val root = settings.getJSONObject("root")
    if (!root.optBoolean("is_set") || root.optString("mode") != "model") return ModelOverride()
    return ModelOverride(root.optional("model_config_id"), root.optional("reasoning_effort"))
}

internal class NewChatRequests(private val origin: HttpUrl) {
    val organizations = origin.resolve("/api/v2/organizations")!!
    val entitlements = origin.resolve("/api/v2/entitlements")!!
    val workspaces = origin.resolve("/api/v2/workspaces")!!.newBuilder()
        .addQueryParameter("q", "owner:me").addQueryParameter("limit", "0").build()
    fun overrides(id: String) = origin.organization(id).addPathSegments("members/me/chats/model-overrides").build()

    fun permissions(organizations: List<Organization>? = null): Request {
        fun check(org: String?): JSONObject {
            val resource = JSONObject().put("resource_type", "chat").put("owner_id", "me")
            if (org == null) resource.put("any_org", true) else resource.put("organization_id", org)
            return JSONObject().put("object", resource).put("action", "create")
        }
        val checks = JSONObject()
        if (organizations == null) checks.put("createChat", check(null))
        else organizations.forEach { checks.put(it.id, check(it.id)) }
        return origin.authCheck(checks)
    }

    fun create(
        organization: String,
        input: TurnInput,
        mcp: List<String>,
        workspace: String?,
        project: String?,
        planning: Boolean,
        deferred: Boolean = false,
    ): Request {
        require(validResourceId(organization) && (!deferred || workspace != null))
        val fields = input.fields(deferred).put("organization_id", organization).put("client_type", "ui")
            .put("workspace_id", workspace).put("project_id", project)
        return firstTurn(origin.resolve("/api/v2/chats")!!, fields, mcp, planning)
    }

    fun firstMessage(chat: HttpUrl, input: TurnInput, mcp: List<String>, planning: Boolean) =
        firstTurn(chat.newBuilder().addPathSegment("messages").build(), input.fields(), mcp, planning)

    private fun firstTurn(url: HttpUrl, fields: JSONObject, mcp: List<String>, planning: Boolean): Request {
        if (mcp.isNotEmpty()) fields.put("mcp_server_ids", JSONArray(mcp))
        if (planning) fields.putPlanMode(true)
        return Request.Builder().url(url).post(fields.jsonBody()).build()
    }
}
