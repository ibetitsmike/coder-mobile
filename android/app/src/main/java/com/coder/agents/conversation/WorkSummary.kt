package com.coder.agents.conversation

import com.coder.agents.chats.optional
import java.time.Instant
import java.time.format.DateTimeParseException
import org.json.JSONObject

private const val maxJsDateSeconds = 8_640_000_000_000L

internal fun JSONObject.partTime(key: String): Instant? {
    val stamp = optional(key) ?: return null
    return try {
        Instant.parse(stamp).takeIf { it.epochSecond in -maxJsDateSeconds..maxJsDateSeconds }
    } catch (_: DateTimeParseException) {
        null
    }
}

internal data class WorkSummary(
    val start: Long? = null,
    val end: Long? = null,
    val hiddenSteps: Int = 0,
) {
    val duration get() = if (start != null && end != null) end - start else null

    fun include(time: Instant?): WorkSummary {
        val ms = time?.toEpochMilli() ?: return this
        return copy(start = minOf(ms, start ?: ms), end = maxOf(ms, end ?: ms))
    }

    operator fun plus(other: WorkSummary): WorkSummary {
        if (other == Empty) return this
        if (this == Empty) return other
        return WorkSummary(
            start = listOfNotNull(start, other.start).minOrNull(),
            end = listOfNotNull(end, other.end).maxOrNull(),
            hiddenSteps = hiddenSteps + other.hiddenSteps,
        )
    }

    companion object {
        val Empty = WorkSummary()
    }
}
