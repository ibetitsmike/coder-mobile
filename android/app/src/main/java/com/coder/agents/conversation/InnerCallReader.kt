package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONException

/** The inner calls of one message, which its `bash` calls share. */
internal data class InnerCalls(
    val calls: List<InnerCall> = emptyList(),
    val loading: Boolean = false,
    val failed: Boolean = false,
    /** The watch can go on from here without a gap. Null before a read and after a watch. */
    val cursor: Long? = null,
    /** The `bash` calls that had ended when the last read began. */
    private val covered: Set<String> = emptySet(),
    private val asked: Set<String> = emptySet(),
) {
    fun running(bashId: String) = calls.any { it.bashId == bashId && it.running }

    private fun needs(bashId: String) = failed || bashId !in covered || running(bashId)

    fun ask(bashId: String) = if (needs(bashId)) copy(loading = true, failed = false, asked = asked + bashId) else this

    fun wanted(ended: Set<String>) = asked + ended

    /** Goes on loading when a `bash` call that ended during the read was opened. */
    fun read(snapshot: InnerSnapshot, wanted: Set<String>) = copy(calls = snapshot.calls.newest(calls), covered = wanted,
        loading = !wanted.containsAll(asked), cursor = snapshot.cursor)

    fun watched(ended: Set<String>) = copy(cursor = null, covered = if (cursor == null) covered else covered + ended)

    /** Keeps the calls on screen until the new visit has read them again. */
    fun nextVisit() = InnerCalls(calls)
}

internal data class InnerJournal(val messages: Map<Long, InnerCalls> = emptyMap(), val visit: Int = 0,
    val unavailable: Boolean = false,
    val watching: Boolean = false,
    /** The server has the journal and no watch for it. */
    val watchRefused: Boolean = false) {
    /** The watch brings every change of these calls, so their card does not read them. */
    fun live(messageId: Long) = watching && messages[messageId]?.cursor != null
}

internal class InnerEvent(val cursor: Long, val call: InnerCall?)

private sealed interface Link {
    data object Down : Link
    data object Open : Link
    class Refused(val error: HttpFailure) : Link
}

// As the web. The server looks for new events once a second.
private const val lingerMillis = 5000L
private const val redrawMillis = 250L

/**
 * Reads the inner calls of a message when one of its `bash` cards is opened, and keeps them for the visit.
 * One watch of the chat follows the cards that are open while their command or one of its calls runs.
 */
internal class InnerCallReader(
    private val history: () -> ConversationState?,
    private val load: suspend (Long) -> InnerSnapshot,
) {
    private class Follower(val messageId: Long)

    private val journal = MutableStateFlow(InnerJournal())
    val state: StateFlow<InnerJournal> = journal
    private val followers = MutableStateFlow(emptyList<Follower>())
    private val slots = Semaphore(2)

    fun nextVisit() = journal.update { old ->
        InnerJournal(old.messages.mapValues { it.value.nextVisit() }, old.visit + 1)
    }

    fun open(scope: CoroutineScope, messageId: Long, bashId: String) {
        val before = journal.getAndUpdate { old ->
            if (old.unavailable) old else old.with(messageId, (old.messages[messageId] ?: InnerCalls()).ask(bashId))
        }
        val entry = before.messages[messageId] ?: InnerCalls()
        if (before.unavailable || entry.loading || !entry.ask(bashId).loading) return
        scope.launch { read(messageId) }
    }

    /** [observe] reads a followed message again once it has not failed. */
    fun retry(messageId: Long) = change(messageId) { it.copy(failed = false) }

    /** Runs as long as the card needs the changes of its calls. */
    suspend fun follow(messageId: Long): Nothing {
        val follower = Follower(messageId)
        followers.update { it + follower }
        try {
            awaitCancellation()
        } finally {
            followers.update { it - follower }
        }
    }

    /** [connect] keeps a watch after the cursor that it asks for, until it is cancelled or [HttpFailure] says no. */
    suspend fun observe(connect: suspend (after: () -> Long, onLink: (Boolean) -> Unit, onEvent: suspend (InnerEvent) -> Unit) -> Nothing) =
        coroutineScope {
            launch {
                followers.combine(journal) { cards, now -> now.unread(cards) }.distinctUntilChanged().collect { unread ->
                    for (id in unread) {
                        val before = journal.getAndUpdate { old ->
                            if (old.lacks(id)) old.with(id, (old.messages[id] ?: InnerCalls()).copy(loading = true)) else old
                        }
                        if (before.lacks(id)) launch { read(id) }
                    }
                }
            }
            var refusals = 0
            while (true) {
                val start = followers.combine(journal) { cards, now -> now.start(cards) }.filterNotNull().first()
                val refused = watch(start, connect) { refusals = 0 } ?: continue
                // A cursor that the server does not take gets one new read. Anything else is a server without the watch.
                if (refused.status != 400 || ++refusals > 1) journal.update { it.copy(watchRefused = true) }
            }
        }

    private fun InnerJournal.lacks(messageId: Long): Boolean {
        if (unavailable || watchRefused) return false
        val entry = messages[messageId] ?: return true
        return entry.cursor == null && !entry.loading && !entry.failed
    }

    private fun InnerJournal.unread(cards: List<Follower>) = cards.map { it.messageId }.filter { lacks(it) }.toSet()

    /** Waits for every read on its way, because its cursor can be older than the others. */
    private fun InnerJournal.start(cards: List<Follower>): Long? {
        if (unavailable || watchRefused || messages.values.any { it.loading } || unread(cards).isNotEmpty()) return null
        return cards.mapNotNull { messages[it.messageId]?.cursor }.minOrNull()
    }

    private suspend fun watch(start: Long,
        connect: suspend (() -> Long, (Boolean) -> Unit, suspend (InnerEvent) -> Unit) -> Nothing,
        onOpen: () -> Unit): HttpFailure? {
        var ended = emptyMap<Long, Set<String>>()
        try {
            journal.update { old ->
                // A read from before the start has a gap.
                old.copy(watching = true, messages = old.messages.mapValues { (_, entry) ->
                    if ((entry.cursor ?: start) < start) entry.copy(cursor = null) else entry
                })
            }
            return coroutineScope {
                val link = MutableStateFlow<Link>(Link.Down)
                // A slow screen holds the socket back instead of collecting calls.
                val arrived = Channel<InnerCall>(64)
                var cursor = start
                val socket = launch {
                    try {
                        connect({ cursor }, { open -> if (open) onOpen(); link.value = if (open) Link.Open else Link.Down }) { event ->
                            event.call?.let { arrived.send(it) }
                            cursor = event.cursor
                        }
                    } catch (error: HttpFailure) {
                        link.value = Link.Refused(error)
                    }
                }
                val merges = launch {
                    while (true) {
                        merge(arrived.receive(), arrived)
                        delay(redrawMillis)
                    }
                }
                while (true) {
                    followers.combine(link) { cards, now -> cards.isEmpty() || now is Link.Refused }.first { it }
                    val done = journal.value.messages.keys.associateWith { history()?.endedBashCalls(it).orEmpty() }
                    // Null stays quiet for the whole time. True has a card again, false lost the connection.
                    val change = withTimeoutOrNull(lingerMillis) {
                        followers.combine(link) { cards, now ->
                            if (now is Link.Refused) false else if (cards.isNotEmpty()) true else if (now == Link.Down) false else null
                        }.filterNotNull().first()
                    }
                    if (change == true) continue
                    // After a lost connection an open card reads once more, or its calls would run forever.
                    if (change == null) ended = done
                    break
                }
                socket.cancelAndJoin()
                merges.cancelAndJoin()
                arrived.tryReceive().getOrNull()?.let { merge(it, arrived) }
                (link.value as? Link.Refused)?.error
            }
        } finally {
            journal.update { old ->
                old.copy(watching = false, messages = old.messages.mapValues { (id, entry) -> entry.watched(ended[id].orEmpty()) })
            }
        }
    }

    private fun merge(first: InnerCall, rest: Channel<InnerCall>) {
        val calls = mutableListOf(first)
        while (true) calls += rest.tryReceive().getOrNull() ?: break
        val byMessage = calls.groupBy { it.messageId }
        // A message without an entry has no card that was open.
        journal.update { old ->
            old.copy(messages = old.messages.mapValues { (id, entry) ->
                byMessage[id]?.let { entry.copy(calls = entry.calls.newest(it)) } ?: entry
            })
        }
    }

    private suspend fun read(messageId: Long) {
        try {
            while (true) {
                val entry = journal.value.messages[messageId] ?: return
                val wanted = entry.wanted(history()?.endedBashCalls(messageId).orEmpty())
                val snapshot = slots.withPermit { load(messageId) }
                currentCoroutineContext().ensureActive()
                val after = journal.updateAndGet { old ->
                    old.messages[messageId]?.let { old.with(messageId, it.read(snapshot, wanted)) } ?: old
                }
                if (after.messages[messageId]?.loading != true) return
            }
        } catch (e: IOException) {
            currentCoroutineContext().ensureActive()
            if (e is HttpFailure && (e.status == 403 || e.status == 404)) {
                journal.update { InnerJournal(visit = it.visit, unavailable = true) }
            } else fail(messageId)
        } catch (_: JSONException) {
            fail(messageId)
        } catch (_: StackOverflowError) {
            // Android's parser, with a journal that is nested too deeply.
            fail(messageId)
        }
    }

    private fun fail(messageId: Long) = change(messageId) { it.copy(loading = false, failed = true) }

    private fun change(messageId: Long, edit: (InnerCalls) -> InnerCalls) = journal.update { old ->
        old.messages[messageId]?.let { old.with(messageId, edit(it)) } ?: old
    }

    private fun InnerJournal.with(messageId: Long, calls: InnerCalls) = copy(messages = messages + (messageId to calls))
}
