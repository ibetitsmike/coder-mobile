package com.coder.agents.alerts

import android.content.Context
import android.content.SharedPreferences
import androidx.core.content.edit
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.coder.agents.Launcher
import com.coder.agents.auth.Account
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.appLockKey
import com.coder.agents.auth.configuredKey
import com.coder.agents.auth.preferences
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAccess
import com.coder.agents.workspaces.WorkspaceAction
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.actions
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

internal const val backgroundMinutesKey = "background_minutes"
internal val checkIntervals = listOf(15, 30, 60, 120)
internal const val defaultCheckMinutes = 15
private const val generationKey = "background_generation"
private const val ledgerKey = "background_ledger"
private const val maxPendingReads = 3
private const val retryReadTimeoutMillis = 5_000L

private data class PendingRead(val pending: Pending?)

internal fun deferredChatIds(candidates: List<ChatSummary>, failed: Set<String>): Set<String> =
    candidates.filterIndexed { index, chat -> index >= maxPendingReads || chat.id in failed }
        .mapTo(mutableSetOf()) { it.id }

internal suspend fun retryableBuildIds(
    rows: List<Workspace>,
    valid: () -> Boolean = { true },
    access: suspend (Workspace) -> WorkspaceAccess,
): Set<String> {
    val retries = mutableSetOf<String>()
    withTimeoutOrNull(retryReadTimeoutMillis) {
        for (row in rows.take(maxPendingReads)) {
            if (!valid()) break
            val permissions = try {
                access(row)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                continue
            }
            if (WorkspaceAction.Retry in row.actions(permissions)) retries += row.build.id
        }
    }
    return retries
}

internal fun SharedPreferences.alertEnabled(kind: NotificationKind) = getBoolean(configuredKey, false) &&
    getBoolean(kind.key, kind.enabled(NotificationChoices()))

internal class BackgroundChecks(private val context: Context, val account: Account) {
    private val prefs = context.preferences(account)
    private val notifications = AlertNotifications(context, account.host, account)
    val generation get() = prefs.getString(generationKey, null)
    private val minutes get() = prefs.getInt(backgroundMinutesKey, 0)
    private val routes = AlertDestinations(prefs)
    private var history: AlertLedger? = null
    val ledger: AlertLedger?
        get() = if (generation == null) null else history ?: AlertLedger(prefs.getString(ledgerKey, null)).also { history = it }

    fun schedule() {
        val interval = minutes
        if (interval !in checkIntervals) {
            if (generation != null) disable()
            return
        }
        val id = generation ?: UUID.randomUUID().toString().also { prefs.edit { putString(generationKey, it) } }
        val request = PeriodicWorkRequestBuilder<AlertWorker>(interval.toLong(), TimeUnit.MINUTES)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setInputData(workDataOf(generationKey to id))
            .build()
        WorkManager.getInstance(context).enqueueUniquePeriodicWork("alerts:$id", ExistingPeriodicWorkPolicy.UPDATE, request)
    }

    fun disable() {
        val id = generation
        prefs.edit { remove(generationKey); remove(ledgerKey) }
        history = null
        clear()
        if (id != null) WorkManager.getInstance(context).cancelUniqueWork("alerts:$id")
    }

    fun clear() = routes.clear(notifications::cancelBackground)

    fun save() {
        if (generation != null) history?.let { prefs.edit { putString(ledgerKey, it.encode()) } }
    }

    private fun enabled() = NotificationKind.entries.filterTo(mutableSetOf()) {
        it != NotificationKind.Working && prefs.alertEnabled(it) && notifications.allowed(it)
    }

    suspend fun run(id: String, saved: SavedSessions) {
        val interval = minutes
        val kinds = enabled()
        fun valid() = generation == id && interval == minutes && interval in checkIntervals &&
            account in saved.deployments.accounts && enabled() == kinds
        if (!valid()) return
        if (kinds.isEmpty()) {
            current().history = null
            prefs.edit { remove(ledgerKey) }
            clear()
            if (AlertReceiver.active == null && notifications.hasWorking()) {
                val session = saved.session(account)
                if (!valid()) return
                val reads = AlertReads(account, session::get)
                val chats = read { reads.chats() }
                if (!valid()) return
                if (chats != null) notifications.clearFinishedWorking(chats)
            }
            return
        }
        val session = saved.session(account)
        if (!valid()) return
        val reads = AlertReads(account, session::get)
        val chats = read { reads.chats() }
        val builds = if (NotificationKind.Failures in kinds && valid()) read { reads.builds() } else null
        val messages = if (NotificationKind.NeedsYou in kinds && valid()) read { reads.messages() } else null
        if (!valid()) return
        // Resolve pending questions and plans before publishing. Foreground events can arrive during these reads,
        // so apply the snapshot to the current ledger again only after the last suspension.
        val preview = AlertLedger(current().ledger?.encode() ?: return)
        val pending = mutableMapOf<String, Pending>()
        var deferred = emptySet<String>()
        if (chats != null && NotificationKind.NeedsYou in kinds) {
            val candidates = preview.chats(chats).filter { it.second == NotificationKind.Finishes }.map { it.first }
            val failed = mutableSetOf<String>()
            for (chat in candidates.take(maxPendingReads)) {
                if (!valid()) return
                val result = read {
                    PendingRead(reads.pending(chat.id) { question -> preview.announced(chat.id, question) })
                }
                if (result == null) failed += chat.id
                else result.pending?.let { pending[chat.id] = it }
            }
            deferred = deferredChatIds(candidates, failed)
        }
        val api = WorkspaceBuilds(account.origin, send = session::request)
        val retries = retryableBuildIds(builds?.let(preview::builds).orEmpty(), valid = ::valid, access = api::access)
        currentCoroutineContext().ensureActive()
        if (!valid()) return
        current().publish(chats, builds, messages, pending, deferred, retries, kinds)
    }

    private fun current() = AlertReceiver.active?.background?.takeIf { it.account === account } ?: this

    private fun publish(
        chats: List<ChatSummary>?,
        builds: List<Workspace>?,
        messages: List<InboxItem>?,
        pending: Map<String, Pending>,
        deferred: Set<String>,
        retries: Set<String>,
        kinds: Set<NotificationKind>,
    ) {
        if (AlertReceiver.active == null && chats != null) notifications.clearFinishedWorking(chats)
        val ledger = ledger ?: return
        val changes = buildList<Alert> {
            if (chats != null) for ((chat, kind) in ledger.chats(chats, deferred)) {
                val turn = Turn(chat.id, chat.title, chat.status, chat.updatedAt, chat.lastTurn, kind,
                    if (kind == NotificationKind.Failures) chat.error else chat.lastTurn.takeIf { kind == NotificationKind.Finishes })
                val result = pending[chat.id]
                val question = result?.question?.takeUnless { it.async && ledger.announced(chat.id, it.id) }
                add(ChatAlert(turn, question, plan = result?.plan == true))
            }
            if (builds != null) ledger.builds(builds).forEach { add(BuildAlert(it, it.build.id in retries)) }
            if (NotificationKind.NeedsYou !in kinds) ledger.forgetMessages()
            else if (messages != null) ledger.messages(messages).forEach {
                if (AlertReceiver.active?.takeIf { it.background === this@BackgroundChecks }?.inboxOpen != true) {
                    add(MessageAlert(it))
                }
            }
        }
        val posted = changes.filter { it.kind in kinds }.take(20)
        for (alert in posted) {
            val question = (alert as? ChatAlert)?.question?.takeIf { it.async }
            if (question != null) ledger.announce(alert.id, question.id)
        }
        save()
        for (alert in posted) {
            routes.remember(alert, notifications::cancelBackground)
            try {
                notifications.postBackground(alert, prefs.getBoolean(appLockKey, false))
            } catch (_: SecurityException) {
                clear()
                break
            }
        }
    }

    private suspend fun <T> read(block: suspend () -> T): T? = try {
        withContext(Dispatchers.Default) { block() }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }
}

class AlertWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val id = inputData.getString(generationKey) ?: return Result.failure()
        try {
            withTimeoutOrNull(45_000) {
                val saved = SavedSessions.get(applicationContext)
                val account = saved.load().accounts.singleOrNull {
                    applicationContext.preferences(it).getString(generationKey, null) == id
                } ?: return@withTimeoutOrNull
                withContext(Dispatchers.Main.immediate) {
                    BackgroundChecks(applicationContext, account).run(id, saved)
                }
            }
        } catch (_: SessionExpired) {
            if (AlertReceiver.active == null) Launcher.accountEnded(applicationContext)
            // The work itself was not cancelled.
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // A later periodic run can retry without waking the device again now.
        }
        return Result.success()
    }
}
