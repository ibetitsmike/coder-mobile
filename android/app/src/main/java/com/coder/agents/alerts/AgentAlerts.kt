package com.coder.agents.alerts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import androidx.compose.runtime.snapshotFlow
import androidx.core.app.RemoteInput
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.appLockKey
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.ConversationState
import com.coder.agents.startedWindows
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.actions
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.yield

class AlertReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val alerts = active ?: return AlertNotifications(context, "").clear()
        val action = intent.action ?: return
        val reply = RemoteInput.getResultsFromIntent(intent)?.getCharSequence("reply")?.toString()
        val result = goAsync()
        alerts.receive(action.substringBefore(':'), action.substringAfter(':'), reply).invokeOnCompletion { result.finish() }
    }

    internal companion object {
        var active: AgentAlerts? = null
    }
}

internal class AgentAlerts(
    context: Context,
    private val session: Session,
    private val prefs: SharedPreferences,
    parent: CoroutineScope,
    private val workspaces: WorkspaceController,
) {
    private val scope = CoroutineScope(parent.coroutineContext + SupervisorJob(parent.coroutineContext[Job]))
    private val account = session.account
    private val notifications = AlertNotifications(context, account.host)
    val background = BackgroundChecks(context, account)
    private var saving: Job? = null
    private val turns = TurnAlerts(account.id)
    private val builds = BuildAlerts(account.id)
    private val shown = linkedMapOf<String, Alert>()
    private val resolving = mutableMapOf<String, Job>()
    private val sending = mutableMapOf<String, String>()
    private val watchState = ChatWatchState()
    private var watchedUntil: Instant? = null
    private var watchEnd: Job? = null
    // The chats on screen, once for each window.
    private val visible = mutableListOf<String>()
    private val locked get() = prefs.getBoolean(appLockKey, false)
    private val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == backgroundMinutesKey) background.schedule()
        if (key == appLockKey || NotificationKind.entries.any { it.key == key }) {
            background.clear()
            reconcile(redraw = key == appLockKey)
        }
    }

    init {
        notifications.clear()
        AlertReceiver.active = this
        prefs.registerOnSharedPreferenceChangeListener(listener)
        background.schedule()
        watch(workspaces)
    }

    /** Alerts about the builds in a window's list. The windows share what was seen, so a build alerts once. */
    fun watch(workspaces: WorkspaceController) = scope.launch {
        // A change since the phone saved the page is not news.
        snapshotFlow { with(workspaces.feed) { page.takeUnless { stale } } }.collect { page ->
            val rows = page?.rows.orEmpty()
            val changed = builds.changes(rows)
            val duplicates = mutableSetOf<String>()
            background.ledger?.let { ledger ->
                for (row in rows) {
                    if (row.ownerId == account.id && !ledger.foreground(row)) duplicates.add(row.id)
                }
                background.save()
            }
            changed.forEach { buildChanged(it, announce = it.id !in duplicates) }
        }
    }

    fun watch(watching: Boolean) {
        if (watching) {
            val restarted = watchState.start()
            watchEnd?.cancel()
            watchEnd = null
            watchedUntil = null
            if (restarted) shown.values.filter { it.kind == NotificationKind.Working }.forEach(::display)
            return
        }
        val ended = watchState.end(Instant.now()) ?: return
        watchedUntil = ended
        watchEnd?.cancel()
        watchEnd = scope.launch {
            // A rotation can end and restart a watch before this runs.
            delay(2_000)
            if (watchState.expire()) {
                watchEnd = null
                shown.values.filter { it.kind == NotificationKind.Working }.forEach(::display)
            }
        }
    }

    fun close() {
        prefs.unregisterOnSharedPreferenceChangeListener(listener)
        scope.cancel()
        background.save()
        if (AlertReceiver.active === this) {
            AlertReceiver.active = null
            notifications.clear()
        }
    }

    private fun enabled(kind: NotificationKind) = AlertReceiver.active === this && prefs.alertEnabled(kind) && notifications.allowed(kind)

    fun reconcile(redraw: Boolean = false) {
        for (alert in shown.values.toList()) {
            if (!enabled(alert.kind)) remove(alert)
            else if (redraw) display(alert)
        }
    }

    private fun buildChanged(row: Workspace, announce: Boolean) {
        val id = row.alertId
        resolving.remove(id)?.cancel()
        shown[id]?.let(::remove)
        if (!announce || row.ownerId != account.id || row.build.status != BuildStatus.Failed || !enabled(NotificationKind.Failures)) return
        resolve(id, load = { WorkspaceAction.Retry in row.actions(workspaces.builds.access(row)) }) { retry ->
            BuildAlert(row, retry == true)
        }
    }

    private fun <T> resolve(id: String, load: suspend () -> T, alert: (T?) -> Alert?) {
        resolving[id] = scope.launch {
            val result = try {
                load()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
            resolving.remove(id)
            alert(result)?.let(::display)
        }
    }

    fun observe(chat: ChatSummary, event: String?) {
        if (AlertReceiver.active !== this) return
        val last = turns[chat.id]
        val turn = turns.update(chat, event) ?: return
        val ledger = background.ledger
        val announce = ledger?.foreground(chat) != false
        // A chat page arrives as one synchronous burst. Persist once per burst.
        if (ledger != null && saving?.isActive != true) saving = scope.launch {
            yield()
            background.save()
        }
        val previous = shown[turn.id] as? ChatAlert
        if (last?.status == turn.status && turn.kind != null) {
            if (previous != null) display(previous.refreshed(turn))
            return
        }
        resolving.remove(turn.id)?.cancel()
        if (previous != null) remove(previous)
        if (!announce) return
        val kind = turn.kind ?: return
        // A turn that finished while the app was away is no news, and one on screen is seen.
        val chimes = event != null && kind == NotificationKind.Finishes && chat.id !in visible
        if (kind != NotificationKind.Finishes || !enabled(NotificationKind.NeedsYou)) {
            tell(ChatAlert(turn), chimes)
            return
        }
        resolve(turn.id, load = {
            withContext(Dispatchers.Default) {
                val page = ConversationRequests(account.origin, turn.id).page(fetch = session::get)
                ConversationState.seed(turn.id, page).pending()
            }
        }) { pending ->
            turns[turn.id]?.let { tell(ChatAlert(it, pending?.question, plan = pending?.plan == true), chimes) }
            null
        }
    }

    private fun tell(alert: ChatAlert, chimes: Boolean) {
        display(alert)
        // Looking for a pending question or plan takes a request, and the user can leave the app or open the chat meanwhile.
        if (!chimes || startedWindows == 0 || alert.id in visible || !prefs.getBoolean(completionSoundKey, false)) return
        if (!enabled(alert.kind) || !notifications.audible(alert.kind)) notifications.chime()
    }

    suspend fun follow(feed: ConversationFeed) {
        visible.add(feed.id)
        try {
            showSteps(feed)
        } finally {
            visible.remove(feed.id)
        }
    }

    private suspend fun showSteps(feed: ConversationFeed) {
        feed.view.collect { view ->
            val alert = shown[feed.id] as? ChatAlert ?: return@collect
            if (alert.turn.status != ChatStatus.Running || locked) return@collect
            val step = view.workingStep()
            if (step != alert.step) {
                display(alert.copy(step = step))
                delay(1_000)
            }
        }
    }

    private fun display(alert: Alert) {
        if (!enabled(alert.kind)) return
        if (alert is ChatAlert && alert.kind == NotificationKind.Working && !watchState.watching &&
            shown[alert.id]?.kind != NotificationKind.Working) return
        if (shown.size >= 20 && alert.id !in shown) remove(shown.values.first())
        shown[alert.id] = alert
        try {
            notifications.update(shown.values, locked, alert, watchedUntil.takeIf { watchState.stale })
        } catch (_: SecurityException) {
            remove(alert)
        }
    }

    private fun remove(alert: Alert) {
        if (shown.remove(alert.id, alert)) {
            notifications.cancel(alert, sending[alert.key] == "reply")
            if (AlertReceiver.active === this) {
                notifications.update(shown.values, locked, watchedUntil = watchedUntil.takeIf { watchState.stale })
            }
        }
    }

    fun open(key: String): Alert? {
        val alert = shown.values.find { it.key == key } ?: return null
        if (alert.kind != NotificationKind.Working) remove(alert)
        return alert
    }

    fun receive(key: String, name: String, reply: String?) = scope.launch {
        val alert = shown.values.find { it.key == key } ?: return@launch
        if (name == "dismiss") return@launch remove(alert)
        if (alert is BuildAlert) {
            if (name == "retry" && alert.retry && !locked && enabled(alert.kind) &&
                workspaces.submit(alert.row, WorkspaceAction.Retry) != null) remove(alert)
            return@launch
        }
        if (alert !is ChatAlert) return@launch
        val action = when {
            name == "stop" && alert.turn.status == ChatStatus.Running -> TurnAction.Stop
            alert.question != null -> {
                val text = if (name == "reply") reply else name.toIntOrNull()?.let(alert.question.choices::getOrNull)
                if (text.isNullOrBlank()) return@launch
                TurnAction.Answer(alert.question, text)
            }
            else -> return@launch
        }
        fun valid(): Boolean {
            val current = shown[alert.id] as? ChatAlert ?: return false
            return !locked && current.key == key && current.turn.updated == alert.turn.updated && enabled(alert.kind)
        }
        if (!valid() || key in sending) return@launch
        sending[key] = name
        try {
            val resolved = withTimeoutOrNull(8_000) {
                val request = withContext(Dispatchers.Default) { alert.turn.request(action, account.id, account.origin, session::get) }
                if (request != null && valid()) session.request(request)
                Unit
            }
            if (!valid()) return@launch
            if (resolved != null) remove(shown.getValue(alert.id)) else failure(alert)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (valid()) failure(alert)
        } finally {
            sending.remove(key)
        }
    }

    private fun failure(alert: ChatAlert) {
        display(alert.copy(error = if (alert.question == null) R.string.composer_error else R.string.question_submit_failed))
    }
}
