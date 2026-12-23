package com.coder.agents.conversation

import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.authCheck
import com.coder.agents.wire.decodeOrganizations
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal sealed interface ModelSetup {
    data object Member : ModelSetup
    data class Admin(val providerCount: Int, val providers: HttpUrl, val models: HttpUrl) : ModelSetup
}

internal suspend fun Session.sitePermission(check: String, type: String, action: String): Boolean? = optionalRequest {
    val resource = JSONObject().put("resource_type", type)
    val permission = JSONObject().put("object", resource).put("action", action)
    val checks = JSONObject().put(check, permission)
    val grant = account.origin.authCheck(checks)
    JSONObject(request(grant)).opt(check) as? Boolean
}

internal suspend fun Session.modelSetup(catalog: ModelCatalog, organization: String, slug: String? = null) = optionalRequest {
    val origin = account.origin
    val admin = sitePermission("editDeploymentConfig", "deployment_config", "update") ?: return@optionalRequest null
    if (!admin) return@optionalRequest ModelSetup.Member
    val providers = JSONArray(get(origin.resolve("/api/v2/ai/providers")!!))
    val count = (0 until providers.length()).count { i ->
        val row = providers.getJSONObject(i)
        row.getBoolean("enabled") && row.getString("id") in catalog.availableProviderIds
    }
    val models = origin.resolve("/ai/settings/models")!!.newBuilder()
    if (catalog.options.isEmpty() && catalog.unsupportedProviders.isEmpty()) {
        val name = slug ?: optionalRequest {
            decodeOrganizations(get(NewChatRequests(origin).organizations)).find { it.id == organization }?.slug
        }
        if (!name.isNullOrBlank()) models.addQueryParameter("org", name)
    }
    ModelSetup.Admin(count, origin.resolve("/ai/settings/providers")!!, models.build())
}
