package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.authCheck
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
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

/** Finds out what the chat waits for each time the server holds it for capacity. */
internal suspend fun MutableStateFlow<ConversationView>.watchCapacity(session: Session) {
    map { it.queuedForCapacity }.distinctUntilChanged().collectLatest { queued ->
        if (!queued) return@collectLatest
        val origin = session.account.origin
        val licenses = optionalRequest { JSONObject(session.request(origin.licensePermission())).optBoolean(viewLicenses) } ?: false
        while (true) {
            val notice = optionalRequest {
                val entitlements = try {
                    session.get(NewChatRequests(origin).entitlements)
                } catch (e: HttpFailure) {
                    // A Community build has no entitlements route (getEntitlements, api.ts).
                    if (e.status != 404) throw e
                    "{}"
                }
                CapacityNotice.decode(JSONObject(entitlements), licenses)
            }
            if (notice != null) {
                update { it.copy(capacity = notice) }
                break
            }
            delay(5000)
        }
    }
}
