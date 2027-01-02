package com.coder.agents.chats

import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.organization
import com.coder.agents.wire.validResourceId
import java.time.Instant
import okhttp3.HttpUrl
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

// GET /api/experimental/chats/projects/summaries, the caller's own activity
// in each project and its pin. Pins are per user, so the fields that count
// chats count only the caller's own (DECISIONS O8 amendment, 2026-12-09).
internal data class ProjectSummary(
    val projectId: String,
    val pinned: Boolean = false,
    val pinOrder: Int = 0,
    val ownChatCount: Int = 0,
    val ownUnreadCount: Int = 0,
    val ownRunning: Boolean = false,
    val ownNeedsAttention: Boolean = false,
    val lastActivityAt: Instant? = null,
)

internal fun decodeSummaries(body: String): List<ProjectSummary> {
    val rows = JSONArray(body)
    return List(rows.length()) { index ->
        val row = rows.getJSONObject(index)
        ProjectSummary(
            row.getString("project_id"),
            pinned = row.optBoolean("pinned"),
            pinOrder = row.optInt("pin_order"),
            ownChatCount = row.optInt("own_chat_count"),
            ownUnreadCount = row.optInt("own_unread_count"),
            ownRunning = row.optBoolean("own_running"),
            ownNeedsAttention = row.optBoolean("own_needs_attention"),
            lastActivityAt = (row.opt("last_activity_at") as? String)?.let { time ->
                try {
                    Instant.parse(time)
                } catch (_: Exception) {
                    null
                }
            },
        )
    }
}

// A summaries fetch keeps an in-flight unpin visible until it settles
// (site/src/api/queries/chatProjects.ts:56-86).
internal fun List<ProjectSummary>.maskingUnpins(unpinning: Set<String>): List<ProjectSummary> =
    if (unpinning.isEmpty()) this else map { summary ->
        if (summary.projectId in unpinning) summary.copy(pinned = false, pinOrder = 0) else summary
    }

// getPinnedProjectSummaries: the pinned project IDs, lowest pin_order first.
internal fun List<ProjectSummary>.pinnedIDs(): List<String> =
    filter { it.pinned }.sortedBy { it.pinOrder }.map { it.projectId }

// GET /api/v2/chats/{root}/cost (ProjectChatRow.tsx:51-76).
internal data class ChatCost(
    val totalCostMicros: Long = 0,
    val unpricedRequestCount: Long = 0,
)

internal fun decodeChatCost(body: String): ChatCost {
    val row = JSONObject(body)
    return ChatCost(row.optLong("total_cost_micros"), row.optLong("unpriced_request_count"))
}

internal fun HttpUrl.projectSummaries(): HttpUrl = resolve("/api/experimental/chats/projects/summaries")!!

// These use /api/experimental/organizations (api.ts:3318-3339), not the /api/v2
// organization() builder of the pin routes.
private fun HttpUrl.projectRoute(organization: String, project: String? = null): Request.Builder {
    require(validResourceId(organization) && (project == null || validResourceId(project)))
    val url = resolve("/api/experimental/organizations")!!.newBuilder().addPathSegment(organization).addPathSegments("chats/projects")
    if (project != null) url.addPathSegment(project)
    return Request.Builder().url(url.build())
}

internal fun HttpUrl.projectUrl(project: ChatProject): HttpUrl =
    projectRoute(requireNotNull(project.organization), project.id).build().url

private fun fields(name: String, description: String, icon: String) =
    JSONObject().put("name", name).put("description", description).put("icon", icon).jsonBody()

internal fun HttpUrl.projectCreate(organization: String, name: String, description: String, icon: String): Request =
    projectRoute(organization).post(fields(name, description, icon)).build()

// The web sends all three values, also the unchanged ones.
internal fun HttpUrl.projectUpdate(organization: String, project: String, name: String, description: String, icon: String): Request =
    projectRoute(organization, project).patch(fields(name, description, icon)).build()

internal fun HttpUrl.projectDelete(organization: String, project: String): Request =
    projectRoute(organization, project).delete(empty()).build()

internal fun HttpUrl.projectPin(organization: String, project: String): Request =
    put(organization(organization).addPathSegments("chats/projects").addPathSegment(project).addPathSegment("pin").build())

internal fun HttpUrl.projectUnpin(organization: String, project: String): Request =
    delete(organization(organization).addPathSegments("chats/projects").addPathSegment(project).addPathSegment("pin").build())

// PUT /api/experimental/chats/projects/pins/order: the listed pins take
// 1, 2, ... in that order and the caller's other pins follow.
internal fun HttpUrl.projectPinOrder(ids: List<String>): Request = put(
    resolve("/api/experimental/chats/projects/pins/order")!!,
    JSONObject().put("project_ids", JSONArray(ids)),
)

private fun empty() = ByteArray(0).toRequestBody()

private fun put(url: HttpUrl, body: JSONObject? = null): Request {
    val builder = Request.Builder().url(url)
    return if (body == null) builder.put(empty()).build()
    else builder.put(body.jsonBody()).build()
}

private fun delete(url: HttpUrl): Request = Request.Builder().url(url).delete(empty()).build()

// getActivity (ProjectCard.tsx): the caller's own activity in a project.
internal enum class ProjectActivityKind { NeedsAttention, Thinking, Unread, Read, NoChats }

internal data class ProjectActivity(val kind: ProjectActivityKind, val count: Int = 0)

internal fun activityOf(summary: ProjectSummary): ProjectActivity = when {
    summary.ownNeedsAttention -> ProjectActivity(ProjectActivityKind.NeedsAttention)
    summary.ownRunning -> ProjectActivity(ProjectActivityKind.Thinking)
    summary.ownUnreadCount > 0 -> ProjectActivity(ProjectActivityKind.Unread, summary.ownUnreadCount)
    summary.ownChatCount > 0 -> ProjectActivity(ProjectActivityKind.Read, summary.ownChatCount)
    else -> ProjectActivity(ProjectActivityKind.NoChats)
}

// Without the summaries route the marks come from the loaded top-level own
// chats, with the same precedence.
internal fun loadedActivity(rows: List<ChatSummary>, userId: String): Map<String, ProjectActivity> =
    rows.filter { !it.archived && it.parentId == null && it.ownerId == userId && it.projectId != null }
        .groupBy { it.projectId!! }
        .mapValues { (_, chats) ->
            when {
                chats.any { it.status == ChatStatus.RequiresAction || it.status == ChatStatus.Error || it.status == ChatStatus.Paused } ->
                    ProjectActivity(ProjectActivityKind.NeedsAttention)
                chats.any { it.status.working } ->
                    ProjectActivity(ProjectActivityKind.Thinking)
                else -> chats.count { it.unread }.let { unread ->
                    if (unread > 0) ProjectActivity(ProjectActivityKind.Unread, unread)
                    else ProjectActivity(ProjectActivityKind.Read, chats.size)
                }
            }
        }

internal enum class ProjectTab { Yours, Shared }

internal data class ProjectRow(
    val project: ChatProject,
    val activity: ProjectActivity,
    val lastActivityAt: Instant? = null,
    val pinned: Boolean = false,
    /** The user's own chats, or null from a server that does not count them. */
    val chats: Int? = null,
    val unread: Int = 0,
)

internal data class ProjectSection(val pinned: Boolean, val rows: List<ProjectRow>)

// compareSummaries: pinned projects first in pin order, then the others by
// last activity, newest first, then by name. Without the summaries route the
// rows sort by name only (DECISIONS O8 amendment, 2026-12-09).
private val nameOrder = java.text.Collator.getInstance(java.util.Locale.US).apply {
    strength = java.text.Collator.SECONDARY
}

internal fun projectSections(
    projects: List<ChatProject>,
    summaries: List<ProjectSummary>?,
    tab: ProjectTab,
    userId: String,
    loaded: Map<String, ProjectActivity> = emptyMap(),
): List<ProjectSection> {
    val inTab = projects.filter { (it.owner == userId) == (tab == ProjectTab.Yours) }
    val byID = summaries?.associateBy { it.projectId }.orEmpty()
    val pinned = mutableListOf<Pair<ProjectRow, Int>>()
    val others = mutableListOf<ProjectRow>()
    for (project in inTab) {
        val summary = byID[project.id]
        val row = if (summaries == null) {
            ProjectRow(project, loaded[project.id] ?: ProjectActivity(ProjectActivityKind.NoChats))
        } else {
            ProjectRow(project, summary?.let(::activityOf) ?: ProjectActivity(ProjectActivityKind.NoChats),
                summary?.lastActivityAt, summary?.pinned == true, summary?.ownChatCount ?: 0, summary?.ownUnreadCount ?: 0)
        }
        if (row.pinned) pinned.add(row to (summary?.pinOrder ?: 0)) else others.add(row)
    }
    if (summaries == null) {
        others.sortWith(compareBy(nameOrder) { it.project.name })
    } else {
        others.sortWith(compareByDescending<ProjectRow> { it.lastActivityAt ?: Instant.EPOCH }
            .thenComparator { a, b -> nameOrder.compare(a.project.name, b.project.name) })
    }
    pinned.sortWith(compareBy<Pair<ProjectRow, Int>> { it.second }
        .thenComparator { a, b -> nameOrder.compare(a.first.project.name, b.first.project.name) })
    val sections = mutableListOf<ProjectSection>()
    if (pinned.isNotEmpty()) sections.add(ProjectSection(pinned = true, rows = pinned.map { it.first }))
    if (others.isNotEmpty()) sections.add(ProjectSection(pinned = false, rows = others))
    return sections
}

internal fun projectGroups(
    projects: List<ChatProject>,
    summaries: List<ProjectSummary>?,
    userId: String,
    loaded: Map<String, ProjectActivity> = emptyMap(),
): List<Pair<ProjectTab, List<ProjectRow>>> = listOf(ProjectTab.Yours, ProjectTab.Shared).mapNotNull { group ->
    val rows = projectSections(projects, summaries, group, userId, loaded).flatMap { it.rows }
    if (rows.isEmpty()) null else group to rows
}
