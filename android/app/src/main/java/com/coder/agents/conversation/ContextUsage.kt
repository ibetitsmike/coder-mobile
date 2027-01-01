package com.coder.agents.conversation

import com.coder.agents.wire.optional
import com.coder.agents.wire.organization
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

internal data class TokenUsage(
    val used: Long? = null,
    val limit: Long? = null,
    val estimated: Boolean = false,
    val reported: Boolean = used != null || limit != null,
)

private fun JSONObject.tokens(key: String): Long? {
    val number = opt(key) as? Number ?: return null
    val value = number.toLong()
    return value.takeIf { it in 0..9_007_199_254_740_991L && it.toDouble() == number.toDouble() }
}

internal fun JSONObject.contextUsage(): TokenUsage? {
    val parts = optJSONArray("content")
    for (index in 0 until (parts?.length() ?: 0)) {
        val part = parts?.optJSONObject(index) ?: continue
        val name = part.optional("tool_name")
        if (name != "chat_summarized" && name != "chat_cleared") continue
        val type = part.optional("type")
        if (type != "tool-call" && type != "tool-result") continue
        if (name == "chat_cleared" || type != "tool-result" || part.optBoolean("is_error")) return TokenUsage()
        val result = part.optJSONObject("result") ?: Payload(part.optString("result"), false).fields()
        val estimate = result?.tokens("estimated_context_tokens")?.takeIf { it > 0 } ?: return TokenUsage()
        return TokenUsage(estimate, result.tokens("context_limit_tokens"), estimated = true)
    }
    val usage = optJSONObject("usage") ?: return null
    val counts = listOfNotNull(usage.tokens("input_tokens"), usage.tokens("output_tokens"), usage.tokens("cache_read_tokens"),
        usage.tokens("cache_creation_tokens"))
    val limit = usage.tokens("context_limit")
    return TokenUsage(counts.takeIf { it.isNotEmpty() }?.sum(), limit,
        reported = counts.isNotEmpty() || limit != null || usage.tokens("reasoning_tokens") != null)
}

internal fun List<ChatMessage>.latestUsage(activeLimit: Long?): TokenUsage {
    val usage = asReversed().firstNotNullOfOrNull { it.usage } ?: return TokenUsage()
    if (!usage.estimated) return usage
    val limit = activeLimit?.takeIf { it > 0 } ?: usage.limit?.takeIf { it > 0 } ?: return TokenUsage()
    return usage.copy(limit = limit)
}

internal data class Compaction(val percent: Double?, val organization: Boolean = false, val unavailable: Boolean = false)

/** The threshold of a chat's model as the user can change it. 100 is off. */
internal data class CompactionSetting(
    val model: ChatModel,
    val percent: Int,
    val saved: Boolean,
    private val organizationPoint: Double?,
    private val limit: Long?,
) {
    // Before the first answer only the model says how large the window is.
    val organizationPercent = (limit ?: model.contextLimit).takeIf { it > 0 }?.let { organizationPoint?.times(100)?.div(it) }?.takeIf { it <= 100 }

    /** The override applies when it compacts sooner than [own] or that one is off. */
    fun organizationApplies(own: Int) = organizationPoint != null && organizationPercent != null &&
        (own >= 100 || model.contextLimit <= 0 || organizationPoint < model.contextLimit * own / 100.0)
}

internal enum class CompactionSave { Idle, Saving, SaveFailed, ResetFailed }

internal data class ContextSettings(
    val personal: Map<String, Double>,
    val overrideModel: String?,
    val unavailable: Boolean,
    // The user's own thresholds did not load, so what is saved is not known.
    val personalFailed: Boolean = false,
) {
    // Where the organization's override compacts, in tokens.
    private fun organizationPoint(catalog: ModelCatalog) = catalog.model(overrideModel)?.contextLimit?.takeIf { it > 0 }?.times(0.8)

    fun setting(catalog: ModelCatalog, modelId: String?, limit: Long?): CompactionSetting? {
        val model = catalog.model(modelId)?.takeUnless { personalFailed } ?: return null
        val saved = personal[model.id]
        val percent = (saved ?: model.compressionThreshold)?.toInt() ?: return null
        return CompactionSetting(model, percent, saved != null, organizationPoint(catalog), limit)
    }

    fun withPersonal(model: String, percent: Int?) =
        copy(personal = if (percent == null) personal - model else personal + (model to percent.toDouble()))

    fun resolve(catalog: ModelCatalog, modelId: String?, limit: Long?): Compaction? {
        val model = catalog.model(modelId) ?: return null
        val threshold = personal[model.id] ?: model.compressionThreshold
        val enabled = threshold?.takeIf { it >= 0 && it < 100 }
        val override = organizationPoint(catalog)
        if (override != null && (enabled == null || model.contextLimit <= 0 || override < model.contextLimit * enabled / 100)) {
            if (limit == null || limit <= 0 || override > limit) return null
            return Compaction(override / limit * 100, organization = true)
        }
        return Compaction(enabled, unavailable = unavailable).takeIf { enabled != null || unavailable }
    }

    companion object {
        fun decode(personal: JSONObject?, overrides: JSONObject?): ContextSettings {
            val thresholds = buildMap {
                for (row in personal.objects("thresholds")) {
                    val model = row.optional("model_config_id") ?: continue
                    val percent = row.optDouble("threshold_percent").takeIf { it.isFinite() } ?: continue
                    if (model !in this) put(model, percent)
                }
            }
            val override = overrides.objects("overrides").firstOrNull { it.optional("context") == "compaction" }
            return ContextSettings(thresholds, override?.optional("model_config_id"), overrides == null, personal == null)
        }
    }
}

internal data class ContextResource(
    val kind: String,
    val source: String,
    val status: String,
    val skillName: String?,
    val description: String?,
    val sourcePath: String?,
    val error: String?,
    val tools: List<Pair<String, String?>>,
) {
    val issueName get() = skillName ?: source.substringAfterLast('/').ifEmpty { source }
    val name get() = if (kind == "skill") issueName else source
    val directory get() = when (kind) {
        "instruction_file", "skill" -> source.pathDirname()
        "acp_harness" -> sourcePath.orEmpty()
        else -> ""
    }
}

private fun String.pathDirname(): String = when (val slash = lastIndexOf('/')) {
    -1 -> ""
    0 -> "/"
    else -> substring(0, slash)
}

internal data class PinnedContext(val dirty: Boolean, val error: String?, val resources: List<ContextResource>) {
    companion object {
        fun decode(context: JSONObject): PinnedContext {
            val resources = context.objects("resources").mapNotNull { row ->
                val kind = row.optional("kind") ?: return@mapNotNull null
                val source = row.optional("source").orEmpty()
                val skillName = row.optional("skill_name")?.takeIf { it.isNotBlank() }
                if (source.isBlank() && (kind != "skill" || skillName == null)) return@mapNotNull null
                val tools = row.objects("tools").mapNotNull { tool ->
                    tool.optional("name")?.let { it to tool.optional("description") }
                }
                ContextResource(kind, source, row.optional("status").orEmpty(), skillName,
                    row.optional("skill_description"), row.optional("source_path"), row.optional("error"), tools)
            }
            return PinnedContext(context.optBoolean("dirty"), context.optional("error")?.ifBlank { null }, resources)
        }
    }
}

internal val HttpUrl.compactionThresholds get() = resolve("/api/v2/chats/config/user-compaction-thresholds")!!
internal fun HttpUrl.contextOverrides(org: String) = organization(org).addPathSegments("chats/model-overrides").build()
internal fun ConversationRequests.refreshContext(): Request = Request.Builder().url(chat.newBuilder().addPathSegment("context").build())
    .put(ByteArray(0).toRequestBody()).build()
