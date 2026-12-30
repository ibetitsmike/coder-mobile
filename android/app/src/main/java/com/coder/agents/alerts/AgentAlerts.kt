package com.coder.agents.alerts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import androidx.compose.runtime.snapshotFlow
import androidx.core.app.RemoteInput
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.appLockKey
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationRequests
import com.coder.agents.conversation.ConversationState
import com.coder.agents.conversation.withNestedCalls
import com.coder.agents.startedWindows
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.actions
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield

internal fun foregroundUnread(chat: ChatSummary, event: String?, visible: List<String>, markedUnread: Boolean): Boolean =
    when {
        event == null -> chat.unread
        event == "status_change" -> chat.id !in visible
        else -> markedUnread
    }

private val questionAlertStatuses = runningStatuses + setOf(ChatStatus.Waiting, ChatStatus.Paused)

private data class QuestionRead(val pending: Pending?)

class AlertReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val key = action.substringBefore(':')
        val name = action.substringAfter(':')
        val reply = RemoteInput.getResultsFromIntent(intent)?.getCharSequence("reply")?.toString()
        val alerts = active
        // Alerts from a check use the detached path even while this app is running.
        if (alerts == null || intent.getBooleanExtra(alertCheckExtra, false)) {
            if (name == "retry") {
                val result = goAsync()
                scope.launch {
                    try {
                        enqueueRetry(context, intent, key)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        showDetachedResult(context, intent.getStringExtra(alertTagExtra), "retry", ActionResult.Failed)
                    } finally {
                        result.finish()
                    }
                }
                return
            }
            if (name == "dismiss" ||
                name != "stop" && name != "reply" && name.toIntOrNull() == null
            ) return
            if (!runningKeys.add(key)) return
            val result = goAsync()
            scope.launch {
                try {
                    receiveDetached(context, intent, name, reply)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    showDetachedResult(context, intent.getStringExtra(alertTagExtra), name, ActionResult.Failed)
                } finally {
                    runningKeys.remove(key)
                    result.finish()
                }
            }
            return
        }
        val result = goAsync()
        alerts.receive(key, name, reply).invokeOnCompletion { result.finish() }
    }

    private suspend fun receiveDetached(context: Context, intent: Intent, name: String, reply: String?) {
        val tag = intent.getStringExtra(alertTagExtra) ?: return
        val result = try {
            withTimeout(8_000) {
                val detached = detachedSession(context, intent.getStringExtra(alertAccountExtra).orEmpty())
                val ready = detached as? DetachedSession.Ready
                    ?: return@withTimeout if (detached is DetachedSession.Locked) ActionResult.Failed else null
                val account = ready.account
                val chat = intent.getStringExtra(alertChatExtra)
                val question = intent.getStringExtra(alertQuestionExtra)
                val action = when {
                    name == "stop" && chat != null -> ChatAction.Stop(chat)
                    name == "reply" && chat != null && question != null ->
                        ChatAction.Answer(chat, question, reply.orEmpty())
                    name.toIntOrNull() != null && chat != null && question != null ->
                        ChatAction.Answer(chat, question, intent.getStringExtra(alertAnswerExtra).orEmpty())
                    else -> return@withTimeout ActionResult.Failed
                }
                perform(action, account.id, account.origin, ready::get) {
                    ready.request(it)
                    Unit
                }
            }
        } catch (_: TimeoutCancellationException) {
            ActionResult.Failed
        } catch (_: SessionExpired) {
            ActionResult.Failed
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            ActionResult.Failed
        }
        showDetachedResult(context, tag, name, result)
    }

    internal companion object {
        var active: AgentAlerts? = null
        private val runningKeys = mutableSetOf<String>()
        private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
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
    private val notifications = AlertNotifications(context, account.host, account)
    val background = BackgroundChecks(context, account)
    private var saving: Job? = null
    private val turns = TurnAlerts(account.id)
    private val waitingFlags = WaitingFlags()
    private val waitingReadTiming = WaitingReadTiming()
    private val builds = BuildAlerts(account.id)
    private val localLedger = AlertLedger()
    private val shown = linkedMapOf<String, Alert>()
    private val resolving = mutableMapOf<String, Job>()
    private val resolveGenerations = mutableMapOf<String, Any>()
    private val plannedReads = mutableMapOf<String, Job>()
    private val sending = mutableMapOf<String, String>()
    private val watchState = ChatWatchState()
    private var watchedUntil: Instant? = null
    private var watchEnd: Job? = null
    // The chats on screen, once for each window.
    private val visible = mutableListOf<String>()
    private var inboxCount = 0
    val inboxOpen get() = inboxCount > 0
    private val locked get() = prefs.getBoolean(appLockKey, false)
    private val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, key ->
        if (key == backgroundMinutesKey) background.schedule()
        if (key == NotificationKind.NeedsYou.key) {
            localLedger.forgetMessages()
            background.ledger?.forgetMessages()
            saveLedger()
        }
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
            // A short disconnect or rotation can be followed by another watch.
            delay(2_000)
            if (watchState.expire()) {
                watchEnd = null
                shown.values.filter { it.kind == NotificationKind.Working }.forEach(::display)
            }
        }
    }

    fun close() {
        prefs.unregisterOnSharedPreferenceChangeListener(listener)
        cancelPlannedReads()
        scope.cancel()
        background.save()
        if (AlertReceiver.active === this) {
            AlertReceiver.active = null
            notifications.clear()
        }
    }

    private fun enabled(kind: NotificationKind) = AlertReceiver.active === this && prefs.alertEnabled(kind) && notifications.allowed(kind)

    fun reconcile(redraw: Boolean = false) {
        if (!enabled(NotificationKind.NeedsYou)) cancelPlannedReads()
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

    private fun <T> resolve(
        id: String,
        load: suspend () -> T,
        cancelExisting: Boolean = true,
        alert: (T?) -> Alert?,
    ) {
        if (cancelExisting) resolving.remove(id)?.cancel()
        val generation = Any()
        resolveGenerations[id] = generation
        resolving[id] = scope.launch {
            val result = try {
                load()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
            // An overlapping repeated read must not let an older result replace a newer alert.
            if (resolveGenerations[id] !== generation) return@launch
            resolving.remove(id)
            resolveGenerations.remove(id)
            alert(result)?.let(::display)
        }
    }

    private fun saveLedger() {
        if (saving?.isActive != true) saving = scope.launch {
            yield()
            background.save()
        }
    }

    fun waiting(flags: Map<String, Boolean>, live: Boolean) {
        if (AlertReceiver.active !== this) return
        val changed = waitingFlags.update(flags) { turns[it] != null }
        for ((chat, waiting) in flags) {
            val turn = turns[chat]
            if (turn == null) {
                cancelPlannedRead(chat)
                continue
            }
            val running = turn.status in runningStatuses && enabled(NotificationKind.NeedsYou)
            val decision = waitingReadTiming.update(
                chat, waiting, live, running, changed = chat in changed,
            )
            when (decision.action) {
                WaitingReadAction.Now -> {
                    plannedReads.remove(chat)?.cancel()
                    if (waiting) readWaitingQuestion(chat, turn, live, repeated = chat !in changed)
                }
                WaitingReadAction.Later -> scheduleWaitingRead(chat, requireNotNull(decision.at), live)
                WaitingReadAction.Nothing -> if (!waiting || !running) cancelPlannedRead(chat)
            }
            if (!waiting && live && turn.status in runningStatuses) {
                resolving.remove(chat)?.cancel()
                val current = shown[chat] as? ChatAlert ?: continue
                if (current.question?.async != true) continue
                remove(current)
                display(ChatAlert(turn))
            }
        }
    }

    private fun readWaitingQuestion(chat: String, turn: Turn, live: Boolean, repeated: Boolean) {
        if (!waitingReadTiming.readStarted(chat)) return
        resolve(
            chat,
            load = {
                waitingQuestion({ questionAnnounced(chat, it) }, retry = !repeated) {
                    readPending(turn) { false }
                }
            },
            cancelExisting = !repeated,
        ) { question ->
            if (question == null) return@resolve null
            val newest = turns[chat] ?: return@resolve null
            if (newest.status !in runningStatuses || !enabled(NotificationKind.NeedsYou) ||
                questionAnnounced(chat, question.id)) return@resolve null
            shown[chat]?.let(::remove)
            tell(ChatAlert(newest, question), chimes = live && chat !in visible)
            null
        }
    }

    private fun scheduleWaitingRead(chat: String, at: Instant, live: Boolean) {
        plannedReads.remove(chat)?.cancel()
        val job = scope.launch(start = CoroutineStart.LAZY) {
            delay((at.toEpochMilli() - System.currentTimeMillis()).coerceAtLeast(0L))
            if (plannedReads[chat] !== currentCoroutineContext()[Job]) return@launch
            plannedReads.remove(chat)
            if (!waitingReadTiming.isPlanned(chat, at)) return@launch
            val turn = turns[chat]
            if (turn == null || turn.status !in runningStatuses || !enabled(NotificationKind.NeedsYou)) {
                cancelPlannedRead(chat)
                return@launch
            }
            readWaitingQuestion(chat, turn, live, repeated = true)
        }
        plannedReads[chat] = job
        job.start()
    }

    private fun cancelPlannedRead(chat: String) {
        plannedReads.remove(chat)?.cancel()
        waitingReadTiming.cancel(chat)
    }

    private fun cancelPlannedReads() {
        plannedReads.values.forEach { it.cancel() }
        plannedReads.clear()
        waitingReadTiming.clear()
    }

    fun observe(chat: ChatSummary, event: String?) {
        if (event == "fork_change" || AlertReceiver.active !== this) return
        if (event == "deleted" || chat.archived) cancelPlannedRead(chat.id)
        val previous = shown[chat.id] as? ChatAlert
        val ledger = background.ledger
        val hadMark = localLedger.hasRunningQuestion(chat.id) || ledger?.hasRunningQuestion(chat.id) == true
        val marked = previous?.question?.takeIf { it.async }?.let { question ->
            questionAnnouncedWhileRunning(chat.id, question.id)
        } == true
        if (event == null && ledger?.refresh(chat) == true) saveLedger()
        val last = turns[chat.id]
        val turn = turns.update(chat, event) ?: return
        val ended = event == "deleted" || chat.archived || turn.status !in runningStatuses &&
            ((last != null && last.status in runningStatuses) || hadMark)
        if (ended || turn.status !in runningStatuses) cancelPlannedRead(turn.id)
        if (ended) {
            localLedger.endTurn(chat.id)
            ledger?.endTurn(chat.id)
        }
        val unread = foregroundUnread(chat, event, visible, ledger?.isUnread(chat.id) == true)
        val announce = ledger?.foreground(chat, unread) != false
        // A chat page arrives as one synchronous burst. Persist once per burst.
        if (ledger != null) saveLedger()
        if (last?.status == turn.status && turn.kind != null) {
            if (previous != null) display(previous.refreshed(turn))
            return
        }
        resolving.remove(turn.id)?.cancel()
        // A turn that finished while the app was away is no news, and one on screen is seen.
        val chimes = event != null && turn.kind == NotificationKind.Finishes && chat.id !in visible
        if (previous != null && observeQuestion(turn, previous, announce, chimes, marked && ended)) return
        if (previous != null) remove(previous)
        if (!announce) return
        val kind = turn.kind ?: return
        if (kind != NotificationKind.Finishes || !enabled(NotificationKind.NeedsYou)) {
            tell(ChatAlert(turn), chimes)
            return
        }
        resolve(turn.id, load = { readPending(turn) { question -> questionAnnounced(turn.id, question) } }) { pending ->
            turns[turn.id]?.let { tell(ChatAlert(it, pending?.question, plan = pending?.plan == true), chimes) }
            null
        }
    }

    private fun observeQuestion(
        turn: Turn,
        previous: ChatAlert,
        announce: Boolean,
        chimes: Boolean,
        announcedDuringTurn: Boolean,
    ): Boolean {
        val question = previous.question?.takeIf { it.async } ?: return false
        if (turn.status !in questionAlertStatuses) return false
        resolve(turn.id, load = { QuestionRead(readPending(turn) { false }) }) { read ->
            val newestTurn = turns[turn.id] ?: turn
            val current = shown[turn.id]
            val currentChat = current as? ChatAlert
            val decision = asyncQuestionAlertDecision(
                newestTurn.status,
                question,
                read?.pending,
                read == null,
                enabled(NotificationKind.Finishes) && newestTurn.kind == NotificationKind.Finishes,
                currentChat?.question?.id == question.id && notifications.active(currentChat.tag) != null,
                announcedDuringTurn,
            )
            when (decision.action) {
                QuestionAlertAction.Keep -> currentChat?.let { display(it.refreshed(newestTurn)) }
                QuestionAlertAction.Remove -> current?.let(::remove)
                QuestionAlertAction.Replace -> {
                    current?.let(::remove)
                    if (announce) {
                        val replacement = decision.pending
                        if (replacement != null) {
                            tell(ChatAlert(newestTurn, replacement.question, plan = replacement.plan), chimes)
                        } else if (newestTurn.kind != null) {
                            tell(ChatAlert(newestTurn), chimes)
                        }
                    }
                }
            }
            null
        }
        return true
    }

    private suspend fun readPending(turn: Turn, announced: (String) -> Boolean): Pending? =
        withContext(Dispatchers.Default) {
            val requests = ConversationRequests(account.origin, turn.id)
            ConversationState.seed(turn.id, requests.page(fetch = session::get))
                .withNestedCalls(requests, session::get).pending(announced)
        }

    private fun questionAnnounced(chat: String, question: String): Boolean {
        val local = localLedger.announced(chat, question)
        return local || background.ledger?.announced(chat, question) == true
    }

    private fun questionAnnouncedWhileRunning(chat: String, question: String): Boolean {
        val local = localLedger.announcedWhileRunning(chat, question)
        return local || background.ledger?.announcedWhileRunning(chat, question) == true
    }

    private fun announceQuestion(alert: ChatAlert) {
        val question = alert.question?.takeIf { it.async } ?: return
        val local = localLedger.announce(alert.id, question.id)
        val backgroundAnnounced = background.ledger?.announce(alert.id, question.id) == true
        if (alert.turn.status in runningStatuses && local) {
            localLedger.announceWhileRunning(alert.id, question.id)
            background.ledger?.announceWhileRunning(alert.id, question.id)
        }
        if (local || backgroundAnnounced) saveLedger()
    }

    fun inboxShown(on: Boolean) {
        inboxCount = (inboxCount + if (on) 1 else -1).coerceAtLeast(0)
    }

    fun messages(items: List<InboxItem>, live: Boolean) {
        if (AlertReceiver.active !== this) return
        fun fresh(ledger: AlertLedger) = if (live) items.filter(ledger::message) else ledger.messages(items)
        val localFresh = fresh(localLedger)
        val fresh = background.ledger?.let { fresh(it) } ?: localFresh
        saveLedger()
        if (!inboxOpen) fresh.forEach { display(MessageAlert(it)) }
    }

    private fun tell(alert: ChatAlert, chimes: Boolean) {
        display(alert)
        // Looking for a pending question or plan takes a request, and the user can leave the app or open the chat meanwhile.
        if (!chimes || startedWindows == 0 || alert.id in visible || !prefs.getBoolean(completionSoundKey, false)) return
        if (!enabled(alert.kind) || !notifications.audible(alert.kind)) notifications.chime()
    }

    suspend fun follow(feed: ConversationFeed) {
        visible.add(feed.id)
        if (background.ledger?.read(feed.id) == true) saveLedger()
        try {
            showSteps(feed)
        } finally {
            visible.remove(feed.id)
            if (background.ledger?.read(feed.id) == true) saveLedger()
        }
    }

    private suspend fun showSteps(feed: ConversationFeed) {
        feed.view.collect { view ->
            val alert = shown[feed.id] as? ChatAlert ?: return@collect
            if (alert.kind != NotificationKind.Working || alert.turn.status != ChatStatus.Running || locked) return@collect
            val step = view.workingStep()
            if (step != alert.step) {
                display(alert.copy(step = step))
                delay(1_000)
            }
        }
    }

    private fun display(alert: Alert) {
        if (!enabled(alert.kind)) return
        if (shown.size >= 20 && alert.id !in shown) remove(shown.values.first())
        shown[alert.id] = alert
        try {
            notifications.update(shown.values, locked, alert, watchedUntil.takeIf { watchState.stale })
            if (alert is ChatAlert) announceQuestion(alert)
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
            if (name == "retry" && alert.retry && !locked && enabled(alert.kind)) {
                display(alert.copy(error = R.string.notify_retrying))
                val submission = workspaces.submit(alert.row, WorkspaceAction.Retry, onResult = { succeeded ->
                    val current = shown[alert.id] as? BuildAlert
                    if (current != null && current.key == alert.key) {
                        if (succeeded) remove(current)
                        else display(current.copy(error = R.string.notify_retry_failed))
                    }
                })
                if (submission == null) display(alert)
            }
            return@launch
        }
        if (alert !is ChatAlert) return@launch
        val action = when {
            name == "stop" -> ChatAction.Stop(alert.id)
            alert.question != null -> {
                val text = if (name == "reply") reply else name.toIntOrNull()?.let(alert.question.choices::getOrNull)
                if (name != "reply" && text == null) return@launch
                ChatAction.Answer(alert.id, alert.question.id, text.orEmpty())
            }
            else -> return@launch
        }
        fun valid(): Boolean {
            val current = shown[alert.id] as? ChatAlert ?: return false
            val sameQuestion = action !is ChatAction.Answer || current.question?.id == action.question
            return !locked && current.key == key && sameQuestion && enabled(current.kind)
        }
        if (!valid() || key in sending) return@launch
        sending[key] = name
        try {
            val result = withContext(Dispatchers.Default) {
                perform(action, account.id, account.origin, session::get) {
                    session.request(it)
                    Unit
                }
            }
            if (!valid()) return@launch
            val current = shown.getValue(alert.id) as ChatAlert
            when (result) {
                ActionResult.Sent -> remove(current)
                ActionResult.Outdated -> if (action is ChatAction.Stop) remove(current) else
                    display(current.copy(closed = true, error = R.string.notify_question_closed))
                ActionResult.Failed -> failure(current, action is ChatAction.Answer)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (valid()) failure(shown.getValue(alert.id) as ChatAlert, action is ChatAction.Answer)
        } finally {
            sending.remove(key)
        }
    }

    private fun failure(alert: ChatAlert, answer: Boolean) {
        display(alert.copy(error = if (answer) R.string.notify_answer_failed else R.string.notify_stop_failed))
    }
}
