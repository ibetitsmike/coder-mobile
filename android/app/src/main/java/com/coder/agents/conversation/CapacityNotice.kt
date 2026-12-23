package com.coder.agents.conversation

import com.coder.agents.wire.authCheck
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal sealed interface CapacityLimit {
    data object Community : CapacityLimit
    data object License : CapacityLimit
    data class AgentHours(val hours: Long) : CapacityLimit
}

internal enum class CapacityAction { LearnMore, ContactSales, StartTrial }

// What the web says about a chat the server holds for capacity (QueuedForCapacityCallout.tsx).
internal data class CapacityNotice(val limit: CapacityLimit, val action: CapacityAction) {
    companion object {
        fun decode(entitlements: JSONObject, managesLicenses: Boolean): CapacityNotice {
            val licensed = entitlements.optBoolean("has_license")
            val hours = entitlements.optJSONObject("features")?.optJSONObject("agent_runtime_hours")
                ?.takeIf { it.optBoolean("enabled") && !it.isNull("hard_limit") && !it.isNull("actual") }
                ?.takeIf { it.getLong("actual") >= it.getLong("hard_limit") }?.getLong("hard_limit")
            return CapacityNotice(
                when {
                    hours != null -> CapacityLimit.AgentHours(hours)
                    licensed -> CapacityLimit.License
                    else -> CapacityLimit.Community
                },
                when {
                    !managesLicenses -> CapacityAction.LearnMore
                    licensed -> CapacityAction.ContactSales
                    else -> CapacityAction.StartTrial
                },
            )
        }
    }
}

internal const val viewLicenses = "viewAllLicenses"

internal fun HttpUrl.licensePermission(): Request = authCheck(JSONObject().put(viewLicenses,
    JSONObject().put("object", JSONObject().put("resource_type", "license")).put("action", "read")))
