package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.Organization
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Runs provider key and model override writes that outlive the page that started them. [version] counts the successful ones. */
internal class ProviderKeyWrites(
    scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
) : CoroutineScope by scope {
    var version by mutableIntStateOf(0)
}

internal enum class ProviderKeyStatus { Disabled, Saved, Shared, None }

// UserAIProviderKeyConfig (`codersdk/chats.go`). The server never returns
// key material. The web maps has_provider_api_key to
// has_central_api_key_fallback (queries/chats.ts:2943).
internal data class ProviderKeyRow(
    val providerId: String,
    val provider: String,
    val displayName: String,
    val enabled: Boolean,
    val hasUserKey: Boolean,
    val hasCentralKey: Boolean,
    val byokEnabled: Boolean,
) {
    val title get() = displayName.ifBlank { provider }

    // The web's first-match table (AgentSettingsAPIKeysPageView.tsx:30-61).
    val status: ProviderKeyStatus get() = when {
        !byokEnabled -> ProviderKeyStatus.Disabled
        hasUserKey -> ProviderKeyStatus.Saved
        hasCentralKey -> ProviderKeyStatus.Shared
        else -> ProviderKeyStatus.None
    }

    val noteRes: Int? get() = when (status) {
        ProviderKeyStatus.Disabled -> R.string.secrets_note_disabled
        ProviderKeyStatus.Saved -> null
        ProviderKeyStatus.Shared -> R.string.secrets_note_shared
        ProviderKeyStatus.None -> R.string.secrets_note_none
    }
}

internal fun decodeProviderKeys(body: String): List<ProviderKeyRow> {
    val rows = JSONArray(body)
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        val provider = row.getJSONObject("provider")
        ProviderKeyRow(
            provider.getString("id").takeIf(::validResourceId) ?: throw JSONException("Invalid provider id"),
            provider.optional("type").orEmpty().trim(),
            provider.optional("display_name").orEmpty().trim(),
            provider.optBoolean("enabled"),
            row.optBoolean("has_user_api_key"),
            row.optBoolean("has_provider_api_key"),
            row.optBoolean("byok_enabled"),
        )
    }
}

internal fun HttpUrl.providerKeys(): HttpUrl = resolve("/api/v2/users/me/ai-provider-keys")!!

internal fun HttpUrl.providerKey(providerId: String): HttpUrl {
    require(validResourceId(providerId))
    return providerKeys().newBuilder().addPathSegment(providerId).build()
}

internal fun HttpUrl.saveProviderKey(providerId: String, apiKey: String): Request =
    Request.Builder().url(providerKey(providerId)).put(JSONObject().put("api_key", apiKey).jsonBody()).build()

internal fun HttpUrl.removeProviderKey(providerId: String): Request =
    Request.Builder().url(providerKey(providerId)).delete().build()

// The enabled models chips read every organization's model list
// (AgentSettingsAPIKeysPage.tsx:8-12). A failed organization reports
// unavailable while the others keep their chips (useOrganizationChatModels.ts).
internal data class OrgModels(val organization: Organization, val catalog: ModelCatalog?)

internal suspend fun Session.providerKeyModels(organizations: List<Organization>): List<OrgModels> = coroutineScope {
    val origin = account.origin
    organizations.map { org -> async {
        OrgModels(org, optionalRequest { modelCatalog(org.id, includeUnavailable = true) })
    } }.awaitAll()
}
