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
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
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
    fun text(id: Int, vararg args: Any): String
}

// The template fields the deprecated notice reads.
internal data class WorkspaceTemplate(val deprecated: Boolean = false, val deprecationMessage: String = "")

// The template's active version, whose message the update notice shows.
internal data class WorkspaceVersion(val id: String, val message: String)

internal fun decodeWorkspaceTemplate(row: JSONObject) =
    WorkspaceTemplate(row.optBoolean("deprecated"), row.string("deprecation_message").orEmpty())

// The reads a notice needs beside the workspace row itself.
internal data class WorkspaceNoticeData(
    val template: WorkspaceTemplate? = null,
    val version: WorkspaceVersion? = null,
    val autostartMismatch: Boolean = false,
    val advancedScheduling: Boolean = false,
)

internal object WorkspaceNotices {
    // The web shows the pending notice once the build has waited this long.
    const val pendingDelaySeconds = 5L

    // The notices for a workspace, warnings first (DECISIONS P26), each group
    // in the web's order. A button shows only for an action the page offers now.
    fun notices(
        workspace: Workspace,
        data: WorkspaceNoticeData = WorkspaceNoticeData(),
        showsPending: Boolean = false,
        available: List<WorkspaceAction>,
        now: Instant,
        locale: Locale = Locale.getDefault(),
        zone: ZoneId = ZoneId.systemDefault(),
        format: NoticeFormat,
    ): List<WorkspaceNotice> {
        val all = buildList {
            val version = data.version?.takeIf { it.id == workspace.activeVersion }
            if (workspace.outdated && version != null) add(update(workspace, version, data.autostartMismatch, format))
            if (workspace.build.status == "running" && !workspace.health.healthy) {
                add(unhealthy(workspace, format))
            }
            if (data.advancedScheduling && workspace.dormant) add(dormant(workspace, now, locale, zone, format))
            if (showsPending && isQueued(workspace)) {
                add(WorkspaceNotice(
                    kind = NoticeKind.Pending,
                    severity = NoticeSeverity.Info,
                    title = format.text(R.string.notice_pending_title),
                    body = NoticeBody.Text(format.text(R.string.notice_pending_detail)),
                    footnote = format.text(R.string.notice_pending_position, workspace.build.queuePosition),
                ))
            }
            val template = data.template
            if (template != null && template.deprecated) {
                add(WorkspaceNotice(
                    kind = NoticeKind.Deprecated,
                    severity = NoticeSeverity.Warning,
                    title = format.text(R.string.notice_deprecated_title),
                    body = template.deprecationMessage.takeIf { it.isNotEmpty() }
                        ?.let { NoticeBody.Markdown(it) },
                ))
            }
        }
            .map { notice -> notice.copy(actions = notice.actions.filter { it !is NoticeAction.Command || it.action in available }) }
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

    private fun update(workspace: Workspace, version: WorkspaceVersion, mismatch: Boolean, format: NoticeFormat): WorkspaceNotice {
        if (needsResolveAutostart(workspace) && mismatch) {
            return WorkspaceNotice(
                kind = NoticeKind.AutostartDisabled,
                severity = NoticeSeverity.Warning,
                title = format.text(R.string.notice_autostart_title),
                body = NoticeBody.Text(format.text(R.string.notice_autostart_detail)),
                actions = listOf(NoticeAction.Command(WorkspaceAction.Update)),
            )
        }
        return WorkspaceNotice(
            kind = NoticeKind.Update,
            severity = NoticeSeverity.Info,
            title = format.text(R.string.notice_update_title),
            body = version.message.takeIf { it.isNotEmpty() }?.let { NoticeBody.Markdown(it) },
            actions = listOf(NoticeAction.Command(WorkspaceAction.Update)),
        )
    }

    private fun unhealthy(workspace: Workspace, format: NoticeFormat): WorkspaceNotice {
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
                    NoticeAction.Command(WorkspaceAction.Restart),
                    troubleshooting,
                ),
            )
        }
    }

    private fun dormant(
        workspace: Workspace, now: Instant, locale: Locale, zone: ZoneId, format: NoticeFormat,
    ): WorkspaceNotice {
        val unused = timeLeft(workspace.lastUsed ?: Instant.EPOCH, now)
            .let { format.text(it.span.plain, it.count) }
        val marked = workspace.dormantAt?.atZone(zone)
            ?.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(locale)).orEmpty()
        val body = workspace.deletingAt?.let { deleting ->
            // The web and iOS read "June 15, 2026 at 9:30 AM"; Java's combined
            // localized style writes a comma, so the day and time are joined.
            val at = deleting.atZone(zone)
            val day = DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(locale).format(at)
            val time = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale).format(at)
            NoticeBody.Text(format.text(R.string.notice_dormant_deleting, unused, marked, "$day at $time"))
        } ?: NoticeBody.Text(format.text(R.string.notice_dormant_detail, unused, marked))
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
}

// The extra reads a detail page makes for its notices (DECISIONS P26), each only
// while its notice can show. A failed read keeps the previous answer.
internal suspend fun loadNotices(
    session: Session,
    requests: BuildRequests,
    workspace: Workspace,
    previous: WorkspaceNoticeData = WorkspaceNoticeData(),
): WorkspaceNoticeData = withContext(Dispatchers.Default) {
    val template = async {
        optionalRequest { JSONObject(session.get(requests.template(workspace))) }
            ?.takeIf { it.optString("id") == workspace.templateId }?.let(::decodeWorkspaceTemplate)
    }
    val version = async {
        workspace.activeVersion?.takeIf { workspace.outdated }?.let { id ->
            optionalRequest { JSONObject(session.get(requests.version(id))) }
                ?.takeIf { it.optString("id") == id && it.optString("template_id") == workspace.templateId }
                ?.let { WorkspaceVersion(id, it.string("message").orEmpty()) }
        }
    }
    val mismatch = async {
        if (!WorkspaceNotices.needsResolveAutostart(workspace)) null
        else optionalRequest {
            JSONObject(session.get(requests.resolveAutostart(workspace.id))).optBoolean("parameter_mismatch")
        }
    }
    val scheduling = async {
        if (!workspace.dormant) null
        else optionalRequest { featureVisible(session.get(requests.entitlements), "advanced_template_scheduling") }
    }
    WorkspaceNoticeData(
        template = template.await() ?: previous.template,
        version = version.await() ?: previous.version,
        autostartMismatch = mismatch.await() ?: previous.autostartMismatch,
        advancedScheduling = scheduling.await() ?: previous.advancedScheduling,
    )
}
