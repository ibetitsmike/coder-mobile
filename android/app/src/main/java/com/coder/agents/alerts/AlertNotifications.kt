package com.coder.agents.alerts

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.notification.StatusBarNotification
import android.text.format.DateFormat
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput
import com.coder.agents.AlertRoute
import com.coder.agents.MainActivity
import com.coder.agents.R
import com.coder.agents.internalIntent
import com.coder.agents.auth.Account
import com.coder.agents.windowKey
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.PendingQuestion
import com.coder.agents.conversation.markdownText
import com.coder.agents.workspaces.Workspace
import java.time.Instant
import java.util.Date
import java.util.UUID

internal const val alertAccountExtra = "alert_account"
internal const val alertChatExtra = "alert_chat"
internal const val alertChatKeyExtra = "alert_chat_key"
internal const val alertWorkspaceExtra = "alert_workspace"
internal const val alertBuildExtra = "alert_build"
internal const val alertTagExtra = "alert_tag"
internal const val alertCheckExtra = "alert_check"
internal const val alertQuestionExtra = "alert_question"
internal const val alertAnswerExtra = "alert_answer"

internal sealed class Alert {
    abstract val id: String
    abstract val key: String
    open val tag get() = key
    abstract val kind: NotificationKind
    abstract val title: String
    abstract val body: String?
    open val error: Int? = null
}

internal data class ChatAlert(
    val turn: Turn,
    val question: PendingQuestion? = null,
    val plan: Boolean = false,
    val workspace: Boolean = false,
    override val error: Int? = null,
    val step: String? = null,
    override val key: String = UUID.randomUUID().toString(),
    val closed: Boolean = false,
) : Alert() {
    override val id = turn.id
    override val title = turn.title
    override val body = when {
        question != null -> question.questions.first().question
        plan || workspace -> null
        else -> step ?: turn.body
    }
    override val kind = if (closed || question != null || plan || workspace) NotificationKind.NeedsYou else requireNotNull(turn.kind)
    override val tag: String
        get() = if (kind == NotificationKind.Working) chatAlertKey(id) else key

    fun refreshed(next: Turn): ChatAlert = if (kind == NotificationKind.Working && next.updated != turn.updated) {
        copy(turn = next, key = UUID.randomUUID().toString(), error = null)
    } else copy(turn = next)
}

internal data class BuildAlert(
    val row: Workspace,
    val retry: Boolean,
    override val error: Int? = null,
    override val key: String = UUID.randomUUID().toString(),
) : Alert() {
    override val id = row.alertId
    override val title = row.name
    override val kind = NotificationKind.Failures
    override val body = row.build.error?.trim()?.ifEmpty { null }
}

internal data class MessageAlert(
    val item: InboxItem,
    override val key: String = UUID.randomUUID().toString(),
) : Alert() {
    override val id = "message/${item.id}"
    override val title = markdownText(item.title)
    override val body = markdownText(item.content)
    override val kind = NotificationKind.NeedsYou
}

internal class AlertNotifications(
    private val context: Context,
    private val host: String,
    private val account: Account? = null,
) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val group = UUID.randomUUID().toString()
    private var grouped = false

    fun allowed(kind: NotificationKind): Boolean = manager.areNotificationsEnabled() &&
        (manager.getNotificationChannel(kind.key)?.importance ?: 0) > NotificationManager.IMPORTANCE_NONE

    /** Whether a notification of this kind makes a sound of its own. */
    fun audible(kind: NotificationKind): Boolean =
        manager.getNotificationChannel(kind.key)?.let { it.importance >= NotificationManager.IMPORTANCE_DEFAULT && it.sound != null } == true

    fun chime() = playChime(context)

    fun clear() {
        manager.activeNotifications.filter { it.id == 1 || it.id == 2 }.forEach { manager.cancel(it.tag, it.id) }
    }

    private fun isWorking(notification: StatusBarNotification) =
        notification.id == 1 && notification.notification.channelId == NotificationKind.Working.key

    fun hasWorking() = manager.activeNotifications.any(::isWorking)

    fun clearFinishedWorking(chats: List<ChatSummary>) {
        val tags = chats.filter { it.status != ChatStatus.Running && it.status != ChatStatus.Interrupting }
            .mapTo(mutableSetOf()) { chatAlertKey(it.id) }
        if (tags.isEmpty()) return
        val active = manager.activeNotifications
        val finished = active.filter {
            isWorking(it) && it.tag in tags
        }
        if (finished.isEmpty()) return
        finished.forEach { manager.cancel(it.tag, it.id) }
        cancelSummaryIfLast(active.count { it.id == 1 } - finished.size)
    }

    private fun cancelSummaryIfLast(remaining: Int) {
        if (remaining == 0) manager.cancel(2)
    }

    fun cancelBackground(key: String) = manager.cancel(key, 3)
    fun postBackground(alert: Alert, locked: Boolean) = post(alert, locked, background = true)

    fun cancel(alert: Alert, replying: Boolean) {
        if (replying && allowed(alert.kind)) {
            manager.notify(alert.tag, 1, builder(alert).setContentTitle(context.getString(R.string.app_name))
                .setSilent(true).setTimeoutAfter(1_000).build())
        } else manager.cancel(alert.tag, 1)
    }

    fun active(tag: String): StatusBarNotification? = manager.activeNotifications.firstOrNull {
        (it.id == 1 || it.id == 3) && it.tag == tag
    }

    fun cancelActive(tag: String, replying: Boolean = false) {
        val active = manager.activeNotifications
        val current = active.firstOrNull { (it.id == 1 || it.id == 3) && it.tag == tag } ?: return
        val id = current.id
        if (replying) {
            val kind = NotificationKind.entries.firstOrNull { it.key == current.notification.channelId }
            if (kind != null && allowed(kind)) {
                // A reply gets one last silent update before Android removes it.
                manager.notify(tag, id, NotificationCompat.Builder(context, current.notification)
                    .clearActions().setContentTitle(context.getString(R.string.app_name))
                    .setSilent(true).setTimeoutAfter(1_000).build())
            } else manager.cancel(tag, id)
        } else manager.cancel(tag, id)
        if (id == 1) cancelSummaryIfLast(active.count { it.id == 1 } - 1)
    }

    fun updateActive(tag: String, text: Int, closed: Boolean = false) {
        val current = active(tag) ?: return
        val notification = current.notification
        val value = context.getString(text)
        val builder = NotificationCompat.Builder(context, notification).setOnlyAlertOnce(true)
            .setContentText(value).setStyle(NotificationCompat.BigTextStyle().bigText(value))
        if (closed) builder.clearActions()
        manager.notify(tag, current.id, builder.build())
    }

    private fun broadcast(alert: Alert, action: String, background: Boolean = false, mutable: Boolean = false): PendingIntent {
        val intent = Intent(context, AlertReceiver::class.java).setAction("${alert.key}:$action")
        if (account != null) {
            intent.putExtra(alertAccountExtra, account.windowKey)
                .putExtra(alertTagExtra, alert.tag)
            if (background) intent.putExtra(alertCheckExtra, true)
            when (alert) {
                is ChatAlert -> {
                    intent.putExtra(alertChatExtra, alert.id)
                    alert.question?.let { question ->
                        intent.putExtra(alertQuestionExtra, question.id)
                        if (action != "reply") action.toIntOrNull()?.let { index ->
                            question.choices.getOrNull(index)?.let { text -> intent.putExtra(alertAnswerExtra, text) }
                        }
                    }
                }
                is BuildAlert -> intent.putExtra(alertWorkspaceExtra, alert.row.id)
                    .putExtra(alertBuildExtra, alert.row.build.id)
                is MessageAlert -> Unit
            }
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (mutable) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, 0, intent, flags)
    }

    private fun Alert.notificationBody(): String? = when (this) {
        is ChatAlert -> body?.let { text ->
            text + if (question?.secret == true) "\n${context.getString(R.string.question_secret)}" else ""
        }
        else -> body
    }

    private fun builder(alert: Alert) = NotificationCompat.Builder(context, alert.kind.key).apply {
        if (alert is ChatAlert) {
            addExtras(Bundle().apply { putString(alertChatKeyExtra, chatAlertKey(alert.id)) })
        }
    }.setSmallIcon(R.drawable.ic_notification)
        .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
        .setOnlyAlertOnce(true)
        .setAllowSystemGeneratedContextualActions(false)
        .setGroup(group.takeIf { grouped })
        .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)

    fun activeChatAlert(chat: String): StatusBarNotification? = manager.activeNotifications.firstOrNull {
        (it.id == 1 || it.id == 3) && it.notification.channelId == NotificationKind.NeedsYou.key &&
            it.notification.extras.getString(alertChatKeyExtra) == chatAlertKey(chat)
    }

    fun cancelChatAlert(chat: String) {
        val active = manager.activeNotifications
        val cancelled = active.filter {
            it.id == 1 && it.notification.extras.getString(alertChatKeyExtra) == chatAlertKey(chat)
        }
        if (cancelled.isEmpty()) return
        cancelled.forEach { manager.cancel(it.tag, it.id) }
        cancelSummaryIfLast(active.count { it.id == 1 } - cancelled.size)
    }

    fun update(alerts: Collection<Alert>, locked: Boolean, changed: Alert? = null, watchedUntil: Instant? = null) {
        val wasGrouped = grouped
        grouped = alerts.size > 1
        if (grouped != wasGrouped) {
            alerts.forEach { post(it, locked, watchedUntil = watchedUntil) }
            if (!grouped) manager.cancel(2)
        } else if (changed != null) post(changed, locked, watchedUntil = watchedUntil)
        if (!grouped) return
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val summary = builder(alerts.first()).setGroupSummary(true).setNumber(alerts.size)
            .setContentTitle(context.getString(R.string.app_name)).setContentIntent(open)
        if (!locked) summary.setContentText(host)
        manager.notify(2, summary.build())
    }

    private fun post(alert: Alert, locked: Boolean, background: Boolean = false, watchedUntil: Instant? = null) {
        val intent = context.internalIntent(AlertRoute.prefix + alert.key)
        val open = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        val notification = builder(alert).setContentIntent(open)
        val workingText = if (alert is ChatAlert && alert.kind == NotificationKind.Working) {
            watchedUntil?.let {
                context.getString(R.string.notify_was_working,
                    DateFormat.getTimeFormat(context).format(Date.from(it)))
            }
        } else null
        if (locked) {
            notification.setVisibility(NotificationCompat.VISIBILITY_SECRET)
                .setContentTitle(context.getString(R.string.app_name))
                .setContentText(workingText ?: context.getString(alert.kind.title))
        } else {
            val text = alert.error?.let(context::getString) ?: workingText ?: alert.notificationBody()
                ?: context.getString(if (alert is ChatAlert && alert.plan) R.string.notify_plan_ready else when (alert.kind) {
                    NotificationKind.NeedsYou -> if (alert is ChatAlert && alert.workspace) R.string.workspace_request_title else R.string.chat_row_requires_action
                    NotificationKind.Working -> if (alert is ChatAlert && alert.turn.status == ChatStatus.Interrupting) R.string.composer_interrupting else R.string.working
                    NotificationKind.Failures -> R.string.notify_failed_fallback
                    NotificationKind.Finishes -> R.string.notify_finished_fallback
                })
            notification.setContentTitle(alert.title.ifBlank { context.getString(R.string.app_name) }).setSubText(host)
                .setContentText(text).setStyle(NotificationCompat.BigTextStyle().bigText(text))
        }
        if (background) notification.setAutoCancel(true)
        else notification.setDeleteIntent(broadcast(alert, "dismiss"))
        if (alert is BuildAlert) {
            if (!locked && alert.retry) {
                notification.addAction(action(alert, "retry", context.getString(R.string.chat_retry), background).build())
            }
            if (!background) notification.addAction(0, context.getString(R.string.ws_build_log), open)
        } else if (alert is ChatAlert && alert.kind == NotificationKind.Working) {
            if (watchedUntil == null) {
                notification.setOngoing(true).setCategory(NotificationCompat.CATEGORY_PROGRESS)
                if (Build.VERSION.SDK_INT >= 36) {
                    notification.setRequestPromotedOngoing(true)
                        .setStyle(NotificationCompat.ProgressStyle().setProgressIndeterminate(true))
                } else notification.setProgress(0, 0, true)
            }
            if (!locked && alert.turn.status == ChatStatus.Running) {
                notification.addAction(action(alert, "stop", context.getString(R.string.composer_stop)).build())
            }
            notification.addAction(0, context.getString(R.string.notify_open), open)
        } else if (!locked && alert is ChatAlert && !alert.closed && alert.question?.questions?.size == 1 &&
            !alert.question.secret) {
            val choices = alert.question.choices
            if (choices.size <= 2) choices.forEachIndexed { index, label ->
                notification.addAction(action(alert, index.toString(), label, background).build())
            }
            val label = context.getString(R.string.notify_reply)
            notification.addAction(action(alert, "reply", label, background)
                .addRemoteInput(RemoteInput.Builder("reply").setLabel(label).apply {
                    if (choices.size > 2) setChoices(choices.toTypedArray())
                }.build())
                .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY).build())
        }
        if (background) manager.notify(alert.key, 3, notification.build())
        else manager.notify(alert.tag, 1, notification.build())
    }

    private fun action(alert: Alert, name: String, label: String, background: Boolean = false) =
        NotificationCompat.Action.Builder(0, label,
            broadcast(alert, name, background = background, mutable = name == "reply"))
            .setAuthenticationRequired(true).setAllowGeneratedReplies(false).setShowsUserInterface(false)
}
