package com.coder.agents.conversation

import com.coder.agents.chats.optional
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

internal data class Organization(val id: String, val name: String, val default: Boolean, val slug: String = name,
    val icon: String? = null)
internal data class ChatWorkspace(val id: String, val name: String, val organization: String, val connected: Boolean = false)
internal data class ModelOverride(val model: String? = null, val effort: String? = null)

internal fun decodeOrganizations(body: String): List<Organization> {
    val rows = JSONArray(body)
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        Organization(row.getString("id"), row.optional("display_name")?.takeIf { it.isNotBlank() } ?: row.getString("name"),
            row.optBoolean("is_default"), row.getString("name"),
            row.optional("icon")?.takeIf { it.isNotBlank() })
    }.filter { validResourceId(it.id) }
}

internal fun decodeWorkspaces(body: String): List<ChatWorkspace> {
    val rows = JSONObject(body).getJSONArray("workspaces")
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        ChatWorkspace(row.getString("id"), row.getString("name"), row.getString("organization_id"), BoundWorkspace.decode(row).connectedRoot)
    }.filter { validResourceId(it.id) }.distinctBy { it.id }
}

internal fun multipleOrganizations(body: String) = featureVisible(body, "multiple_organizations")

internal fun featureVisible(body: String, name: String): Boolean {
    val entitlements = JSONObject(body)
    val feature = entitlements.optJSONObject("features")?.optJSONObject(name) ?: return false
    val limit = feature.optLong("limit")
    val actual = feature.optLong("actual")
    return entitlements.optBoolean("has_license") && feature.optBoolean("enabled") &&
        feature.optString("entitlement") in setOf("entitled", "grace_period") &&
        (limit == 0L || actual == 0L || limit >= actual)
}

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
