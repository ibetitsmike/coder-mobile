package com.coder.agents.conversation

import com.coder.agents.wire.optional
import org.json.JSONObject

/** Why a turn failed (chatError.ts:54-74). Without a [message] the app has its own. */
internal data class TurnError(val message: String?, val kind: String? = null, val detail: String? = null,
    val provider: String? = null, val httpStatus: Int? = null) {
    val statusPage get() = providerStatusPage(kind, provider)

    companion object {
        fun decode(json: JSONObject?): TurnError? {
            val message = json?.filled("message") ?: return null
            return TurnError(message, json.filled("kind"), json.filled("detail"), json.filled("provider"),
                json.optInt("status_code").takeIf { it > 0 })
        }
    }
}

internal data class TurnRetry(val attempt: Int, val error: String, val retryingAt: String?, val kind: String? = null,
    val provider: String? = null) {
    val statusPage get() = providerStatusPage(kind, provider)
}

internal fun JSONObject.filled(name: String): String? = optional(name)?.trim()?.ifEmpty { null }

// getProviderStatusURL (chatStatusHelpers.ts:60-69).
private fun providerStatusPage(kind: String?, provider: String?): String? =
    "https://status.anthropic.com".takeIf { kind == "overloaded" && provider.equals("anthropic", ignoreCase = true) }
