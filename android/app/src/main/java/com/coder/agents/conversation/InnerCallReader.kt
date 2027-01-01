package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import org.json.JSONException

/** The inner calls of one message, which its `bash` calls share. */
internal data class InnerCalls(
    val calls: List<InnerCall> = emptyList(),
    val loading: Boolean = false,
    val failed: Boolean = false,
    /** The `bash` calls that had ended when the last read began. */
    private val covered: Set<String> = emptySet(),
    private val asked: Set<String> = emptySet(),
) {
    private fun needs(bashId: String) = failed || bashId !in covered || calls.any { it.bashId == bashId && it.running }

    fun ask(bashId: String) = if (needs(bashId)) copy(loading = true, failed = false, asked = asked + bashId) else this

    fun wanted(ended: Set<String>) = asked + ended

    /** Goes on loading when a `bash` call that ended during the read was opened. */
    fun read(calls: List<InnerCall>, wanted: Set<String>) =
        copy(calls = calls, covered = wanted, loading = !wanted.containsAll(asked))

    /** Keeps the calls on screen until the new visit has read them again. */
    fun nextVisit() = InnerCalls(calls)
}

internal data class InnerJournal(val messages: Map<Long, InnerCalls> = emptyMap(), val visit: Int = 0,
    val unavailable: Boolean = false)

/** Reads the inner calls of a message when one of its `bash` cards is opened, and keeps them for the visit. */
internal class InnerCallReader(
    private val history: () -> ConversationState?,
    private val load: suspend (Long) -> List<InnerCall>,
) {
    private val journal = MutableStateFlow(InnerJournal())
    val state: StateFlow<InnerJournal> = journal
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

    private suspend fun read(messageId: Long) {
        try {
            while (true) {
                val entry = journal.value.messages[messageId] ?: return
                val wanted = entry.wanted(history()?.endedBashCalls(messageId).orEmpty())
                val calls = slots.withPermit { load(messageId) }
                currentCoroutineContext().ensureActive()
                val after = journal.updateAndGet { old ->
                    old.messages[messageId]?.let { old.with(messageId, it.read(calls, wanted)) } ?: old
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

    private fun fail(messageId: Long) = journal.update { old ->
        old.messages[messageId]?.let { old.with(messageId, it.copy(loading = false, failed = true)) } ?: old
    }

    private fun InnerJournal.with(messageId: Long, calls: InnerCalls) = copy(messages = messages + (messageId to calls))
}
