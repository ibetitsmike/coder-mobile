package com.coder.agents.conversation

import com.coder.agents.auth.Session
import com.coder.agents.wire.decodeOrganizations
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal const val overrideRoot = "root"
internal const val overrideGeneral = "general"
internal const val overrideExplore = "explore"
internal val overrideContexts = listOf(overrideRoot, overrideGeneral, overrideExplore)

internal const val overrideModeModel = "model"
internal const val overrideModeChatDefault = "chat_default"
internal const val overrideModeDeploymentDefault = "deployment_default"

// ChatPersonalModelOverride (codersdk/chats.go). Unknown modes and contexts
// stay raw strings so a newer server never fails the screen.
internal data class PersonalOverride(
    val mode: String,
    val modelConfigID: String,
    val reasoningEffort: String?,
    val isSet: Boolean,
)

internal data class PersonalOverrides(
    val enabled: Boolean,
    val root: PersonalOverride?,
    val general: PersonalOverride?,
    val explore: PersonalOverride?,
    val deploymentDefaults: Map<String, String>,
) {
    operator fun get(context: String) = when (context) {
        overrideRoot -> root
        overrideGeneral -> general
        overrideExplore -> explore
        else -> null
    }
}

internal fun parsePersonalOverrides(body: String): PersonalOverrides {
    val json = JSONObject(body)
    fun row(context: String) = json.optJSONObject(context)?.let {
        PersonalOverride(
            it.optString("mode"),
            it.optString("model_config_id"),
            it.optString("reasoning_effort").ifBlank { null },
            it.optBoolean("is_set"),
        )
    }
    val rows = buildMap {
        json.optJSONObject("deployment_defaults")?.let { defaults ->
            for (context in defaults.keys()) {
                put(context, defaults.getJSONObject(context).optString("model_config_id"))
            }
        }
    }
    return PersonalOverrides(json.optBoolean("enabled", true), row(overrideRoot), row(overrideGeneral),
        row(overrideExplore), rows)
}

// PersonalOverrideFormValues (PersonalModelOverrideRow.tsx:29-35).
internal data class OverrideValues(val mode: String, val modelConfigID: String, val reasoningEffort: String)

internal fun defaultOverrideMode(context: String) =
    if (context == overrideRoot) overrideModeChatDefault else overrideModeDeploymentDefault

// toFormValues: a saved override's values, else the context's default mode.
internal fun savedOverrideValues(override: PersonalOverride?, context: String): OverrideValues {
    val saved = override ?: return OverrideValues(defaultOverrideMode(context), "", "")
    val model = saved.mode == overrideModeModel
    return OverrideValues(saved.mode,
        if (model) saved.modelConfigID else "",
        if (model) saved.reasoningEffort.orEmpty() else "")
}

// toUpdateRequest: reasoning_effort rides only with a model.
internal fun overrideUpdateBody(values: OverrideValues): JSONObject {
    val body = JSONObject().put("mode", values.mode).put("model_config_id", values.modelConfigID)
    if (values.mode == overrideModeModel && values.reasoningEffort.isNotBlank()) {
        body.put("reasoning_effort", values.reasoningEffort)
    }
    return body
}

internal class ModelOverridesRequests(private val origin: HttpUrl) {
    fun overrides(id: String): HttpUrl = NewChatRequests(origin).overrides(id)

    // updateUserChatPersonalModelOverride (api.ts:3874-3884).
    fun update(id: String, context: String, values: OverrideValues): Request {
        require(validResourceId(id) && context in overrideContexts)
        val url = overrides(id).newBuilder().addPathSegment(context).build()
        return Request.Builder().url(url).put(overrideUpdateBody(values).jsonBody()).build()
    }
}

// getDefaultModeOptions: the fixed rows the selector lists under Defaults.
internal fun defaultOverrideModes(context: String): List<String> =
    if (context == overrideRoot) listOf(overrideModeChatDefault)
    else listOf(overrideModeDeploymentDefault, overrideModeChatDefault)

// The Agents settings row gate (ChatsSidebar's SettingsPanel.tsx:84): the
// default organization's enabled flag, else the first, else no row.
internal suspend fun Session.defaultOverridesEnabled(): Boolean? {
    val origin = account.origin
    val organizations = decodeOrganizations(get(NewChatRequests(origin).organizations))
    val organization = organizations.firstOrNull { it.default } ?: organizations.firstOrNull() ?: return null
    return parsePersonalOverrides(get(ModelOverridesRequests(origin).overrides(organization.id))).enabled
}
