package com.coder.agents.conversation

import com.coder.agents.wire.validResourceId
import okhttp3.HttpUrl
import org.json.JSONException
import org.json.JSONObject

private val effortScale = listOf("none", "minimal", "low", "medium", "high", "xhigh", "max")

private fun rank(value: String?) = value?.trim()?.lowercase()?.let(effortScale::indexOf) ?: -1

internal fun HttpUrl.spawnModel(organization: String, modelId: String): HttpUrl {
    require(validResourceId(modelId))
    return models(organization).newBuilder().addPathSegment(modelId).build()
}

internal data class SpawnModel(
    val label: String,
    private val defaultRank: Int,
    private val maxRank: Int,
) {
    fun effort(requested: String?): String? {
        val effective = rank(requested).takeIf { it >= 0 } ?: defaultRank
        return effortScale.getOrNull(minOf(effective, maxRank))?.takeUnless { it == "none" }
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
            val config = model.optJSONObject("model_config")?.optJSONObject("reasoning_effort")
            val maxRank = when {
                config == null -> -1
                !config.has("max") -> effortScale.lastIndex
                else -> rank(config.string("max"))
            }
            return SpawnModel(label, rank(config.string("default")), maxRank)
        }
    }
}
