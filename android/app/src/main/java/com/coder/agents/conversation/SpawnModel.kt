package com.coder.agents.conversation

import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import okhttp3.HttpUrl
import org.json.JSONException
import org.json.JSONObject

private fun rank(value: String?) = value?.trim()?.lowercase()?.let(effortScale::indexOf) ?: -1

internal fun HttpUrl.spawnModel(organization: String, modelId: String): HttpUrl {
    require(validResourceId(modelId))
    return models(organization).newBuilder().addPathSegment(modelId).build()
}

internal data class SpawnModel(
    val label: String,
    private val efforts: List<String>,
    private val default: String?,
) {
    // An older server may have no usable default, and then an unknown request has no level.
    fun effort(requested: String?): String? {
        val level = requested?.trim()?.lowercase()
        if (rank(level) < 0 && default == null) return null
        return resolveEffort(level, efforts, default)?.takeUnless { it == "none" }
    }

    companion object {
        fun decode(body: String, modelId: String): SpawnModel? {
            val model = try {
                JSONObject(body)
            } catch (_: JSONException) {
                return null
            }
            if ((model.opt("id") as? String) != modelId) return null
            val label = model.string("display_name").trim().ifEmpty { model.string("model").trim() }
            val efforts = model.optJSONArray("reasoning_efforts")?.strings().orEmpty()
            val default = model.optional("default_reasoning_effort")?.trim()?.ifEmpty { null }
            if (efforts.isNotEmpty()) return SpawnModel(label, efforts, default?.takeIf { it in efforts } ?: efforts.last())
            // Older servers send only the configured default and maximum.
            val config = model.optJSONObject("model_config")?.optJSONObject("reasoning_effort")
            val maxRank = when {
                config == null || default != null || model.has("reasoning_efforts") -> -1
                !config.has("max") -> effortScale.lastIndex
                else -> rank(config.string("max"))
            }
            return SpawnModel(label, effortScale.take(maxRank + 1), effortScale.getOrNull(minOf(rank(config.string("default")), maxRank)))
        }
    }
}
