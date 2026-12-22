package com.coder.agents.workspaces

import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.conversation.featureVisible
import com.coder.agents.conversation.optionalRequest
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONObject

// One of the web's workspace notifications (WorkspaceNotifications.tsx:48-245),
// shown as a card on the detail page (DECISIONS P26).
internal enum class NoticeKind { Update, AutostartDisabled, StartupScript, Agents, Dormant, Pending, Deprecated }

internal enum class NoticeSeverity { Info, Warning }

internal sealed interface NoticeBody {
    data class Text(val text: String) : NoticeBody
    data class Markdown(val source: String) : NoticeBody
}

// A notice button: the page's own update, restart or activate, or the first
// agent's troubleshooting page.
internal sealed interface NoticeAction {
    data class Command(val action: WorkspaceAction) : NoticeAction
    data class Troubleshooting(val url: HttpUrl) : NoticeAction
}

internal data class WorkspaceNotice(
    val kind: NoticeKind,
    val severity: NoticeSeverity,
    val title: String,
    val body: NoticeBody? = null,
    // The pending notice's queue position, a line of its own on the web.
    val footnote: String? = null,
    val actions: List<NoticeAction> = emptyList(),
)

// Resolves a string resource with its placeholders. Composition resolves the
// titles and details the same way the rest of the app does.
internal fun interface NoticeFormat {
    fun text(id: Int, args: List<Any>): String
}

// The template fields the deprecated notice reads.
internal data class WorkspaceTemplate(val deprecated: Boolean = false, val deprecationMessage: String = "")

internal fun decodeWorkspaceTemplate(row: JSONObject) =
    WorkspaceTemplate(row.optBoolean("deprecated"), row.optString("deprecation_message"))

// The reads a notice needs beside the workspace row itself.
internal data class WorkspaceNoticeData(
    val template: WorkspaceTemplate? = null,
    val versionMessage: String? = null,
    val autostartMismatch: Boolean? = null,
    val advancedScheduling: Boolean = false,
)

internal object WorkspaceNotices {
    // The web shows the pending notice once the build has waited this long.
    const val pendingDelaySeconds = 5L

    // The notices for a workspace, warnings first (DECISIONS P26), each group
    // in the web's order.
    fun notices(
        workspace: Workspace,
        data: WorkspaceNoticeData = WorkspaceNoticeData(),
        showsPending: Boolean = false,
        canUpdateWorkspace: Boolean = false,
        now: Instant,
        locale: Locale = Locale.getDefault(),
        zone: ZoneId = ZoneId.systemDefault(),
        format: NoticeFormat,
    ): List<WorkspaceNotice> {
        val all = buildList {
            if (workspace.outdated && data.versionMessage != null) add(update(workspace, data, format))
            if (workspace.build.status == "running" && !workspace.health.healthy) {
                add(unhealthy(workspace, canUpdateWorkspace, format))
            }
            if (data.advancedScheduling && workspace.dormant) add(dormant(workspace, now, locale, zone, format))
            if (showsPending && isQueued(workspace)) {
                add(WorkspaceNotice(
                    kind = NoticeKind.Pending,
                    severity = NoticeSeverity.Info,
                    title = format.text(R.string.notice_pending_title, emptyList()),
                    body = NoticeBody.Text(format.text(R.string.notice_pending_detail, emptyList())),
                    footnote = format.text(R.string.notice_pending_position,
                        listOf(workspace.build.queuePosition)),
                ))
            }
            val template = data.template
            if (template != null && template.deprecated) {
                add(WorkspaceNotice(
                    kind = NoticeKind.Deprecated,
                    severity = NoticeSeverity.Warning,
                    title = format.text(R.string.notice_deprecated_title, emptyList()),
                    body = template.deprecationMessage.takeIf { it.isNotEmpty() }
                        ?.let { NoticeBody.Markdown(it) },
                ))
            }
        }
        return all.filter { it.severity == NoticeSeverity.Warning } + all.filter { it.severity == NoticeSeverity.Info }
    }

    // `updateRequired`: only then can a parameter mismatch stop autostart, so
    // only then is resolve-autostart read (DECISIONS P26).
    fun needsResolveAutostart(workspace: Workspace) =
        workspace.requiresUpdate && !workspace.autostartSchedule.isNullOrEmpty()

    // Whether the build waits in a provisioner queue. The notice shows
    // pendingDelaySeconds after the build was created.
    fun isQueued(workspace: Workspace) = workspace.build.status == "pending" && workspace.build.queueSize > 0

    // Seconds until a queued build's notice shows, zero or less once it shows;
    // null when the build is not queued or has no recorded creation time.
    fun pendingRemaining(workspace: Workspace, now: Instant): Double? {
        if (!isQueued(workspace)) return null
        val created = workspace.build.created ?: return null
        return pendingDelaySeconds - Duration.between(created, now).toMillis() / 1000.0
    }

    private fun update(workspace: Workspace, data: WorkspaceNoticeData, format: NoticeFormat): WorkspaceNotice {
        if (needsResolveAutostart(workspace) && data.autostartMismatch == true) {
            return WorkspaceNotice(
                kind = NoticeKind.AutostartDisabled,
                severity = NoticeSeverity.Warning,
                title = format.text(R.string.notice_autostart_title, emptyList()),
                body = NoticeBody.Text(format.text(R.string.notice_autostart_detail, emptyList())),
                actions = listOf(NoticeAction.Command(WorkspaceAction.Update)),
            )
        }
        return WorkspaceNotice(
            kind = NoticeKind.Update,
            severity = NoticeSeverity.Info,
            title = format.text(R.string.notice_update_title, emptyList()),
            body = data.versionMessage?.takeIf { it.isNotEmpty() }?.let { NoticeBody.Markdown(it) },
            actions = listOf(NoticeAction.Command(WorkspaceAction.Update)),
        )
    }

    private fun unhealthy(workspace: Workspace, canUpdateWorkspace: Boolean, format: NoticeFormat): WorkspaceNotice {
        val troubleshooting = workspace.agents.firstOrNull { !it.troubleshooting.isNullOrEmpty() }
            ?.troubleshooting?.toHttpUrlOrNull()?.let { NoticeAction.Troubleshooting(it) }
        return if (isStartupScriptFailure(workspace)) {
            // Restarting does not fix a broken startup script.
            WorkspaceNotice(
                kind = NoticeKind.StartupScript,
                severity = NoticeSeverity.Warning,
                title = format.text(R.string.notice_startup_title),
                body = NoticeBody.Text(format.text(R.string.notice_startup_detail)),
                actions = listOfNotNull(troubleshooting),
            )
        } else {
            WorkspaceNotice(
                kind = NoticeKind.Agents,
                severity = NoticeSeverity.Warning,
                title = format.text(R.string.notice_agents_title),
                body = NoticeBody.Text(format.text(R.string.notice_agents_detail)),
                actions = listOfNotNull(
                    if (canUpdateWorkspace) NoticeAction.Command(WorkspaceAction.Restart) else null,
                    troubleshooting,
                ),
            )
        }
    }

    private fun dormant(
        workspace: Workspace, now: Instant, locale: Locale, zone: ZoneId, format: NoticeFormat,
    ): WorkspaceNotice {
        val unused = unusedFor(workspace.lastUsed, now, locale, format)
        val marked = workspace.dormantAt?.atZone(zone)
            ?.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(locale)).orEmpty()
        val body = workspace.deletingAt?.let { deleting ->
            // The web and iOS read "June 15, 2026 at 9:30 AM"; Java's combined
            // localized style writes a comma, so the day and time are joined.
            val at = deleting.atZone(zone)
            val day = DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(locale).format(at)
            val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).format(at)
            NoticeBody.Text(format.text(R.string.notice_dormant_deleting, listOf(unused, marked, "$day at $time")))
        } ?: NoticeBody.Text(format.text(R.string.notice_dormant_detail, listOf(unused, marked)))
        return WorkspaceNotice(
            kind = NoticeKind.Dormant,
            severity = NoticeSeverity.Warning,
            title = format.text(R.string.notice_dormant_title),
            body = body,
            actions = listOf(NoticeAction.Command(WorkspaceAction.Activate)),
        )
    }

    // isStartupScriptFailure: every failing agent's lifecycle is start_error.
    private fun isStartupScriptFailure(workspace: Workspace): Boolean {
        val failing = workspace.health.failingAgents.toSet()
        if (failing.isEmpty()) return false
        return workspace.agents.all { it.id !in failing || it.lifecycle == "start_error" }
    }

    // dayjs fromNow(true): the unused time, as the dormant detail reads it.
    private fun unusedFor(used: Instant?, now: Instant, locale: Locale, format: NoticeFormat): String {
        val seconds = Duration.between(used ?: Instant.EPOCH, now).toMillis() / 1000.0
        fun per(unit: Double) = (seconds / unit).roundToInt()
        val minutes = per(60.0)
        val hours = per(3_600.0)
        val days = per(86_400.0)
        val months = per(2_629_746.0)
        val id = when {
            seconds < 45 -> R.string.notice_since_seconds
            seconds < 90 -> R.string.notice_since_minute
            minutes < 45 -> R.string.notice_since_minutes
            minutes < 90 -> R.string.notice_since_hour
            hours < 22 -> R.string.notice_since_hours
            hours < 36 -> R.string.notice_since_day
            days < 26 -> R.string.notice_since_days
            days < 46 -> R.string.notice_since_month
            months < 11 -> R.string.notice_since_months
            months < 18 -> R.string.notice_since_year
            else -> R.string.notice_since_years
        }
        val count = when (id) {
            R.string.notice_since_minutes -> minutes
            R.string.notice_since_hours -> hours
            R.string.notice_since_days -> days
            R.string.notice_since_months -> months
            R.string.notice_since_years -> per(31_556_952.0).coerceAtLeast(2)
            else -> 1
        }
        return format.text(id, listOf(count))
    }
}

// The extra reads one workspace detail page makes for its notices (DECISIONS
// P26): the template for its deprecation, the active version's message only
// while the workspace is outdated, resolve-autostart only when a mismatch
// could disable autostart, and the scheduling entitlement only while the
// workspace is dormant. A failed read leaves that notice out.
internal class WorkspaceNoticesLoader(
    private val session: Session,
    private val requests: BuildRequests,
) {
    suspend fun load(workspace: Workspace): WorkspaceNoticeData =
        withContext(Dispatchers.Default) { fetch(workspace) }

    private suspend fun fetch(workspace: Workspace): WorkspaceNoticeData {
        var data = WorkspaceNoticeData()
        optionalRequest { JSONObject(session.get(requests.template(workspace))) }
            ?.takeIf { it.optString("id") == workspace.templateId }
            ?.let { data = data.copy(template = decodeWorkspaceTemplate(it)) }
        if (workspace.outdated) {
            val version = workspace.activeVersion
            if (version != null) {
                optionalRequest { JSONObject(session.get(requests.version(version))) }
                    ?.takeIf { it.optString("id") == version && it.optString("template_id") == workspace.templateId }
                    ?.let { data = data.copy(versionMessage = it.optString("message")) }
            }
        }
        if (WorkspaceNotices.needsResolveAutostart(workspace)) {
            val mismatch = optionalRequest {
                JSONObject(session.get(requests.resolveAutostart(workspace.id))).optBoolean("parameter_mismatch")
            }
            data = data.copy(autostartMismatch = mismatch)
        }
        if (workspace.dormant) {
            val body = optionalRequest { session.get(requests.entitlements) }
            data = data.copy(advancedScheduling = body != null && featureVisible(body, "advanced_template_scheduling"))
        }
        return data
    }
}

private fun NoticeFormat.text(id: Int): String = text(id, emptyList())
