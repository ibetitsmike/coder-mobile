package com.coder.agents.automations

import com.coder.agents.auth.forSlowAnswer
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import java.util.Locale
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

internal data class AutomationFilter(
    val search: String = "",
    val enabled: Boolean? = null,
    val mine: Boolean = false,
) {
    fun matches(automation: Automation): Boolean {
        if (enabled != null && enabled != automation.enabled) return false
        val query = search.trim().lowercase(Locale.ROOT)
        if (query.isEmpty()) return true
        val fields = mutableListOf(
            automation.name,
            automation.prompt,
            automation.ownerName,
            automation.ownerUsername,
        )
        if (automation.kind == AutomationKind.Event) {
            fields += "mcp event"
            fields += automation.eventName
        }
        if (fields.filterNotNull().any { it.lowercase(Locale.ROOT).contains(query) }) return true
        return automation.ownerUsername == null ||
            (automation.kind == AutomationKind.Event && automation.eventName == null)
    }
}

internal class AutomationRequests(origin: HttpUrl, organization: String) {
    init { require(validResourceId(organization)) }
    private val base = origin.resolve("/api/experimental/organizations")!!.newBuilder()
        .addPathSegment(organization).addPathSegments("chats/automations")

    fun list(filter: AutomationFilter = AutomationFilter()): Request {
        val url = base.build().newBuilder()
        if (filter.mine) url.addQueryParameter("owner", "me")
        filter.enabled?.let { url.addQueryParameter("enabled", it.toString()) }
        val search = filter.search.trim()
        if (search.isNotEmpty()) url.addQueryParameter("q", search)
        return Request.Builder().url(url.build()).build()
    }

    private fun detail(id: String): HttpUrl {
        require(validResourceId(id))
        return base.build().newBuilder().addPathSegment(id).build()
    }

    fun get(id: String): Request = Request.Builder().url(detail(id)).build()

    fun create(body: JSONObject): Request = Request.Builder().url(base.build())
        .post(body.jsonBody()).build()

    fun edit(id: String, body: JSONObject): Request = Request.Builder().url(detail(id))
        .patch(body.jsonBody()).build()

    fun setEnabled(id: String, enabled: Boolean): Request = Request.Builder().url(detail(id))
        .patch(JSONObject().put("enabled", enabled).jsonBody()).build()

    fun run(id: String): Request = Request.Builder()
        .url(detail(id).newBuilder().addPathSegment("runs").build())
        .post(ByteArray(0).toRequestBody()).forSlowAnswer().build()

    fun delete(id: String): Request = Request.Builder().url(detail(id)).delete().build()
}

internal fun canCreate(origin: HttpUrl, user: String, organizations: List<String>): Request {
    val checks = JSONObject()
    for (organization in organizations.distinct()) {
        val resource = JSONObject().put("resource_type", "chat_automation")
            .put("owner_id", user).put("organization_id", organization)
        checks.put("$user:$organization:create", JSONObject()
            .put("object", resource).put("action", "create"))
    }
    return origin.authCheck(checks)
}

internal fun automationPermissions(origin: HttpUrl, automations: List<Automation>): Request {
    val checks = JSONObject()
    val pairs = automations.distinctBy { it.ownerId to it.organizationId }
    for (automation in pairs) {
        val resource = JSONObject().put("resource_type", "chat_automation")
            .put("owner_id", automation.ownerId).put("organization_id", automation.organizationId)
        for (action in listOf("run", "update", "delete")) {
            val key = "${automation.ownerId}:${automation.organizationId}:$action"
            checks.put(key, JSONObject().put("object", resource).put("action", action))
        }
    }
    return origin.authCheck(checks)
}

internal fun decodeAutomationPermissions(body: String, automations: List<Automation>): Map<String, AutomationAccess> {
    val answer = JSONObject(body)
    return automations.distinctBy { it.ownerId to it.organizationId }.associate { automation ->
        val prefix = "${automation.ownerId}:${automation.organizationId}"
        prefix to AutomationAccess(
            run = answer.optBoolean("$prefix:run"),
            update = answer.optBoolean("$prefix:update"),
            delete = answer.optBoolean("$prefix:delete"),
        )
    }
}
