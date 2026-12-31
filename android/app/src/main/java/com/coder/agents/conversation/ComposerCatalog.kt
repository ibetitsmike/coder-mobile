package com.coder.agents.conversation

import com.coder.agents.auth.Session
import com.coder.agents.wire.nilUuid
import com.coder.agents.wire.optional
import java.text.Collator
import java.util.Locale
import kotlin.math.roundToLong
import org.json.JSONArray
import org.json.JSONObject

internal data class ChatModel(
    val id: String,
    val label: String,
    val providerId: String,
    val provider: String,
    val efforts: List<String>,
    val defaultEffort: String?,
    val name: String = label,
    val providerType: String = provider,
    val contextLimit: Long = 0,
    val compressionThreshold: Double? = null,
) {
    private val search = listOf(provider, providerType, label, name, when {
        contextLimit <= 0 -> ""
        contextLimit < 1000 -> contextLimit.toString()
        contextLimit < 999500 -> "${(contextLimit / 1000.0).roundToLong()}K"
        contextLimit % 1_000_000L == 0L -> "${contextLimit / 1_000_000}M"
        else -> String.format(Locale.ROOT, "%.1fM", contextLimit / 1_000_000.0)
    }).joinToString(" ")

    fun matches(query: String) = search.contains(query.trim(), ignoreCase = true)

    fun effort(requested: String?) = resolveEffort(requested, efforts, defaultEffort)
}

// Lowest first (codersdk.ChatModelReasoningEffortValues).
internal val effortScale = listOf("none", "minimal", "low", "medium", "high", "xhigh", "max")

/**
 * The level the server runs a request at (resolveReasoningEffort in
 * reasoningEffort.ts): the lowest offered one that is not below the request,
 * else the highest. A level the scale does not have counts only if it is offered.
 */
internal fun resolveEffort(requested: String?, efforts: List<String>, default: String?): String? {
    val wanted = effortScale.indexOf(requested)
    return when {
        requested != null && requested in efforts -> requested
        wanted >= 0 -> efforts.firstOrNull { effortScale.indexOf(it) >= wanted } ?: efforts.lastOrNull()
        else -> default?.takeIf { it in efforts } ?: efforts.lastOrNull()
    }
}

internal data class ModelCatalog(
    val options: List<ChatModel>,
    val defaultId: String?,
    val needsKey: Boolean,
    val hasConfiguredModels: Boolean = options.isNotEmpty(),
    val availableProviderIds: Set<String> = emptySet(),
    val unsupportedProviders: List<String> = emptyList(),
) {
    val showKeyHelp get() = options.isEmpty() && hasConfiguredModels && needsKey

    fun model(id: String?): ChatModel? = options.find { it.id == modelId(id) }

    fun unavailable(id: String?) = modelId(id) != null && model(id) == null

    fun selected(picked: String?, last: String?): ChatModel? =
        model(picked) ?: model(last) ?: model(defaultId) ?: options.firstOrNull()

    companion object {
        fun decode(body: String, organization: String, includeUnavailable: Boolean = false): ModelCatalog {
            val catalog = JSONObject(body)
            val providers = catalog.getJSONArray("providers").objects().associateBy { it.getString("id") }
            val models = catalog.getJSONArray("models").objects()
            val local = models.filter { it.optional("organization_id") == organization }
            val options = local.mapNotNull { model ->
                if (!model.optBoolean("enabled")) return@mapNotNull null
                val id = modelId(model.optional("id")) ?: return@mapNotNull null
                val providerId = model.optional("ai_provider_id") ?: return@mapNotNull null
                val provider = providers[providerId] ?: return@mapNotNull null
                if (!includeUnavailable && (!provider.optBoolean("available") || !provider.optBoolean("enabled", true))) return@mapNotNull null
                val type = provider.optional("type").orEmpty().trim().lowercase()
                val name = model.optional("model").orEmpty().trim()
                if (type.isBlank() || name.isBlank()) return@mapNotNull null
                ChatModel(id, model.optional("display_name").orEmpty().trim().ifBlank { name }, providerId,
                    provider.optional("display_name").orEmpty().trim().ifBlank { type },
                    model.optJSONArray("reasoning_efforts")?.strings().orEmpty(),
                    model.optional("default_reasoning_effort")?.trim()?.ifEmpty { null }
                        ?: model.optJSONObject("model_config")?.optJSONObject("reasoning_effort")?.optional("default")?.trim(),
                    name, type, model.optLong("context_limit"), model.optDouble("compression_threshold").takeIf { it.isFinite() })
            }
            val order = Collator.getInstance()
            return ModelCatalog(options.sortedWith(compareBy<ChatModel, String>(order) { it.provider }.thenBy(order) { it.label }),
                local.find { it.optBoolean("is_default") }?.optional("id"),
                providers.values.any { it.optional("unavailable_reason") == "user_api_key_required" },
                models.isNotEmpty(), providers.filterValues { it.optBoolean("available") && it.optBoolean("enabled", true) }.keys.toSet(),
                unsupportedNames(catalog, providers.values))
        }

        private fun unsupportedNames(catalog: JSONObject, providers: Collection<JSONObject>): List<String> {
            val unsupported = catalog.optJSONArray("unsupported_providers")?.objects().orEmpty()
            if (unsupported.isEmpty()) return emptyList()
            val types = unsupported.map { it.optional("provider").orEmpty().trim().lowercase() }.toSet()
            if (providers.any { it.optBoolean("enabled") && it.optional("type").orEmpty().trim().lowercase() !in types }) {
                return emptyList()
            }
            return unsupported.map { row ->
                row.optional("display_name").orEmpty().trim().ifBlank { row.optional("provider").orEmpty().trim() }
            }
        }
    }
}

internal fun modelId(value: String?) = value?.trim()?.takeUnless { it.isEmpty() || it == nilUuid }

internal fun JSONArray.objects() = List(length()) { getJSONObject(it) }
internal fun JSONArray.strings() = List(length()) { getString(it) }

internal suspend fun Session.modelCatalog(organization: String, includeUnavailable: Boolean = false): ModelCatalog =
    ModelCatalog.decode(get(account.origin.models(organization)), organization, includeUnavailable)
