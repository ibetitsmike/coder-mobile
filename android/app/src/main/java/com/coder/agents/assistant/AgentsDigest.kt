package com.coder.agents.assistant

import com.coder.agents.alerts.AlertReads
import com.coder.agents.auth.Account
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.decodeChatPage
import com.coder.agents.chats.eligibleForAttention
import com.coder.agents.chats.loadAttention
import com.coder.agents.chats.ownedChats
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl

private const val checkedChats = 12
private const val checksAtOnce = 4
private const val checkMillis = 5_000L

/** What the user's agents are doing (iOS AgentsDigest.swift). */
internal class AgentsDigest(
    val needsYou: List<ChatSummary>,
    // Unread or updated in the last day, so an old failure is not reported again and again.
    val failed: List<ChatSummary>,
    val working: List<ChatSummary>,
    // Recent idle chats that may hold an open question or plan.
    val unchecked: Int,
)

private fun ChatSummary.recent(now: Instant) = unread || Duration.between(updatedAt, now) < Duration.ofDays(1)

internal suspend fun loadAgentsDigest(account: Account, now: Instant = Instant.now(), get: suspend (HttpUrl) -> String): AgentsDigest =
    coroutineScope {
        val active = async { loadAttention(account.origin, account.id, get) }
        val activeRows = active.await()
        val activeIds = activeRows.mapTo(mutableSetOf()) { it.id }
        val idle = decodeChatPage(get(account.origin.ownedChats(0, "status:waiting").build())).rows
            .filter { it.eligibleForAttention(account.id) && it.status == ChatStatus.Waiting && it.id !in activeIds }
        val (needsAnswer, readable) = idle.partition { it.waitsForAnswer }
        // A chat that asked a question or proposed a plan is idle for the server. Only its messages tell.
        val (recent, older) = readable.partition { it.recent(now) }
        val checked = (recent + older).take(checkedChats)
        val reads = AlertReads(account, get)
        val slots = Semaphore(checksAtOnce)
        val asks = checked.map { chat -> async { slots.withPermit { reads.asks(chat.id) ?: reads.asks(chat.id) } } }.awaitAll()
        val byStatus = activeRows.groupBy { it.shownStatus }
        AgentsDigest(
            needsYou = byStatus[ChatStatus.RequiresAction].orEmpty() + needsAnswer +
                checked.filterIndexed { index, _ -> asks[index] == true },
            failed = byStatus[ChatStatus.Error].orEmpty().filter { it.recent(now) },
            working = byStatus[ChatStatus.Running].orEmpty() + byStatus[ChatStatus.Interrupting].orEmpty(),
            unchecked = checked.indices.count { asks[it] == null && it < recent.size } + (recent.size - checkedChats).coerceAtLeast(0),
        )
    }

/** Null when the chat could not be read. */
private suspend fun AlertReads.asks(id: String): Boolean? = try {
    withTimeoutOrNull(checkMillis) { waits(id) }
} catch (e: CancellationException) {
    throw e
} catch (e: SessionExpired) {
    throw e
} catch (_: Exception) {
    null
}
