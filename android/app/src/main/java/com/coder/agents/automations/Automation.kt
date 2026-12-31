package com.coder.agents.automations

import com.coder.agents.wire.partTime
import com.coder.agents.wire.validResourceId
import java.time.Instant
import java.time.format.DateTimeParseException
import org.json.JSONArray
import org.json.JSONObject

internal enum class AutomationKind { Schedule, Event, Unknown }

internal enum class RunOutcome { Accepted, Skipped, Failed, Other }

internal data class AutomationRef(val organization: String, val id: String)

internal data class AutomationRun(
    val at: Instant?,
    val outcome: String,
    val reason: String? = null,
    val chatId: String? = null,
) {
    val runOutcome: RunOutcome
        get() = when (outcome) {
            "accepted" -> RunOutcome.Accepted
            "skipped" -> RunOutcome.Skipped
            "refused" -> RunOutcome.Failed
            else -> RunOutcome.Other
        }
}

internal sealed interface AutomationTarget {
    data class NewChat(val model: String?, val project: String?) : AutomationTarget
    data class ExistingChat(
        val id: String?,
        val title: String,
        val archived: Boolean,
        val readable: Boolean,
    ) : AutomationTarget
    data object Unknown : AutomationTarget
}

internal sealed interface AutomationDetail {
    data class NextRun(val at: Instant) : AutomationDetail
    data class FirstRun(val at: Instant) : AutomationDetail
    data object NoUpcomingRun : AutomationDetail
    data object Paused : AutomationDetail
    data object Ended : AutomationDetail
}

internal data class Automation(
    val id: String,
    val organizationId: String,
    val ownerId: String,
    val ownerName: String?,
    val ownerUsername: String? = null,
    val ownerAvatar: String?,
    val name: String,
    val prompt: String,
    val kind: AutomationKind,
    val enabled: Boolean = false,
    val target: AutomationTarget = AutomationTarget.Unknown,
    val cron: String? = null,
    val zone: String? = null,
    val eventName: String? = null,
    val eventEnded: Boolean = false,
    val nextRun: Instant? = null,
    val nextRuns: List<Instant> = emptyList(),
    val lastRun: AutomationRun? = null,
    val createdAt: Instant? = null,
    val updatedAt: Instant? = null,
) {
    val ref get() = AutomationRef(organizationId, id)
}

internal fun Automation.detail(): AutomationDetail? {
    if (kind == AutomationKind.Unknown) return null
    if (!enabled) return AutomationDetail.Paused
    if (kind == AutomationKind.Event) {
        return if (eventEnded) AutomationDetail.Ended else null
    }
    val at = nextRun ?: return AutomationDetail.NoUpcomingRun
    return if (lastRun == null) AutomationDetail.FirstRun(at) else AutomationDetail.NextRun(at)
}

private fun JSONObject.string(key: String): String? = opt(key) as? String
private fun JSONObject.stringOrEmpty(key: String): String = string(key).orEmpty()
private fun JSONObject.boolean(key: String): Boolean = opt(key) as? Boolean == true

private fun JSONObject.time(key: String): Instant? = if (opt(key) is String) partTime(key) else null

private fun time(value: Any?): Instant? {
    if (value !is String) return null
    return try {
        Instant.parse(value)
    } catch (_: DateTimeParseException) {
        null
    }
}

internal fun decodeRun(row: JSONObject): AutomationRun {
    return AutomationRun(
        at = row.time("at"),
        outcome = row.stringOrEmpty("outcome"),
        reason = row.string("reason")?.ifEmpty { null },
        chatId = row.string("chat_id"),
    )
}

private fun decodeTarget(row: JSONObject): AutomationTarget = when (row.string("target_mode")) {
    "new_chat" -> AutomationTarget.NewChat(
        model = row.string("new_chat_model_config_id"),
        project = row.string("project_id"),
    )
    "existing_chat" -> {
        val chat = row.optJSONObject("target_chat")
        AutomationTarget.ExistingChat(
            id = row.string("target_chat_id"),
            title = chat?.stringOrEmpty("title").orEmpty(),
            archived = chat?.boolean("archived") == true,
            // The id alone is not enough to open a chat the server did not send.
            readable = chat != null,
        )
    }
    else -> AutomationTarget.Unknown
}

internal fun decodeAutomation(row: JSONObject): Automation? {
    val id = row.string("id")?.takeIf(::validResourceId) ?: return null
    val organizationId = row.string("organization_id")?.takeIf(::validResourceId) ?: return null
    val ownerId = row.string("owner_id")?.takeIf(::validResourceId) ?: return null
    val owner = row.optJSONObject("owner")
    val ownerUsername = owner?.string("username")?.ifEmpty { null }
    val ownerName = owner?.string("name")?.ifEmpty { null }
        ?: owner?.string("username")?.ifEmpty { null }
    val event = row.optJSONObject("event")
    val nextRuns = row.optJSONArray("next_run_times")?.let { times ->
        buildList {
            for (index in 0 until times.length()) time(times.opt(index))?.let(::add)
        }
    }.orEmpty()
    return Automation(
        id = id,
        organizationId = organizationId,
        ownerId = ownerId,
        ownerName = ownerName,
        ownerUsername = ownerUsername,
        ownerAvatar = owner?.string("avatar_url"),
        name = row.stringOrEmpty("name"),
        prompt = row.stringOrEmpty("prompt"),
        kind = when (row.string("kind")) {
            "schedule" -> AutomationKind.Schedule
            "mcp_event" -> AutomationKind.Event
            else -> AutomationKind.Unknown
        },
        enabled = row.boolean("enabled"),
        target = decodeTarget(row),
        cron = row.string("schedule_cron"),
        zone = row.string("schedule_time_zone"),
        eventName = event?.string("event_name"),
        eventEnded = event?.string("state") == "terminated",
        nextRun = row.time("schedule_next_run_at"),
        nextRuns = nextRuns,
        lastRun = row.optJSONObject("last_run")?.let(::decodeRun),
        createdAt = row.time("created_at"),
        updatedAt = row.time("updated_at"),
    )
}

internal fun decodeAutomations(body: String): List<Automation> {
    val rows = JSONArray(body)
    return buildList {
        for (index in 0 until rows.length()) {
            val row = rows.opt(index) as? JSONObject ?: continue
            decodeAutomation(row)?.let(::add)
        }
    }
}
