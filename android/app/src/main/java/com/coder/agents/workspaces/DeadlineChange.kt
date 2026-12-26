package com.coder.agents.workspaces

import com.coder.agents.R
import java.time.Instant
import org.json.JSONObject

// Why a build's stop time last changed (coder/coder#31279, DECISIONS P79).
internal data class DeadlineChange(
    val reason: String?,
    val at: Instant?,
    val by: String?,
    // What kept the workspace in use, busiest first.
    val sources: List<String> = emptyList(),
)

private val sourceTypes = setOf("app", "connection", "chat_heartbeat", "chat_workspace_upload")

internal fun decodeDeadlineChange(row: JSONObject): DeadlineChange {
    val sources = row.optJSONArray("sources")
    return DeadlineChange(
        reason = row.string("reason"),
        at = row.time("changed_at"),
        by = row.optJSONObject("changed_by")?.string("username"),
        sources = List(sources?.length() ?: 0) { sources!!.optJSONObject(it) }.filterNotNull()
            .filter { it.string("type") in sourceTypes }.mapNotNull { it.string("display_name") }.distinct(),
    )
}

// deadlineChangeMessage (site/src/utils/schedule.tsx), which tells only when it
// changed if the reason is unknown.
internal fun deadlineMessage(change: DeadlineChange, template: String, required: Boolean, now: Instant, format: NoticeFormat): String? {
    val span = timeLeft(change.at ?: return null, now)
    val since = format.text(span.span.plain, span.count)
    val name = format.text(if (required) R.string.deadline_autostop else R.string.deadline_this)
    val actor = change.by ?: format.text(R.string.deadline_someone)
    return when (change.reason) {
        "build" -> change.by?.let { format.text(R.string.deadline_build, it, since) }
        "activity" -> format.text(R.string.deadline_activity, activityNames(change.sources, format), name, since)
        "user_changed" -> format.text(R.string.deadline_user, actor, name, since)
        "autostop_disabled" -> format.text(R.string.deadline_autostop_off, actor, since)
        "template_schedule" -> if (change.by == null) format.text(R.string.deadline_template, template, since)
            else format.text(R.string.deadline_template_by, change.by, template, since)
        else -> format.text(R.string.deadline_unknown, name.replaceFirstChar { it.uppercase() }, since)
    }
}

private fun activityNames(sources: List<String>, format: NoticeFormat): String {
    val more = sources.size - 3
    val items = sources.take(3) + listOfNotNull(if (more > 0) format.text(R.string.deadline_more, more) else null)
    return when (items.size) {
        0 -> format.text(R.string.deadline_activity_unnamed)
        1 -> items[0]
        2 -> format.text(R.string.deadline_two, items[0], items[1])
        else -> format.text(R.string.deadline_list, items.dropLast(1).joinToString(", "), items.last())
    }
}
