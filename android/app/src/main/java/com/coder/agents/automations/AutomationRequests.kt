package com.coder.agents.automations

import com.coder.agents.wire.authCheck
import com.coder.agents.wire.validResourceId
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal data class AutomationFilter(
    val search: String = "",
    val enabled: Boolean? = null,
    val mine: Boolean = false,
)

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

    fun get(id: String): Request {
        require(validResourceId(id))
        return Request.Builder().url(base.build().newBuilder().addPathSegment(id).build()).build()
    }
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
    val values = answer.optJSONObject("checks") ?: answer
    return automations.distinctBy { it.ownerId to it.organizationId }.associate { automation ->
        val prefix = "${automation.ownerId}:${automation.organizationId}"
        prefix to AutomationAccess(
            run = values.optBoolean("$prefix:run"),
            update = values.optBoolean("$prefix:update"),
            delete = values.optBoolean("$prefix:delete"),
        )
    }
}
