package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONException

private const val olderReadLimit = 50
private val nestedRetryDelays = listOf(2_000L, 5_000L, 15_000L)

/** Loads the nested calls of the messages on screen. */
internal class NestedCallReader(
    private val state: MutableStateFlow<ConversationView>,
    private val load: suspend (Long) -> List<NestedCall>,
) {
    private val retries = MutableStateFlow(0)
    private val slots = Semaphore(2)

    fun retry() { retries.update { it + 1 } }

    /** Runs until it is cancelled. It cancels itself when the server does not give out nested calls, so launch it on its own. */
    suspend fun observe() = coroutineScope {
        val started = mutableSetOf<NestedRead>()
        var olderStarted = 0
        state.map { it.history }
            .distinctUntilChanged { a, b -> a?.messages === b?.messages && a?.nested === b?.nested }
            .map { history -> history?.nestedReads().orEmpty().map { it to history!!.isLastTurn(it.messageId) } }
            .distinctUntilChanged()
            .collect { wanted ->
                for ((read, lastTurn) in wanted) {
                    if (read in started || !lastTurn && olderStarted >= olderReadLimit) continue
                    started += read
                    if (!lastTurn) olderStarted++
                    launch(start = CoroutineStart.UNDISPATCHED) { if (!read(read)) this@coroutineScope.cancel() }
                }
            }
    }

    /** False when the server has no nested calls for this user. */
    private suspend fun read(read: NestedRead): Boolean {
        var failures = 0
        while (true) {
            val retry = retries.value
            try {
                val calls = slots.withPermit { load(read.messageId) }
                currentCoroutineContext().ensureActive()
                updateHistory { it.withNested(read, calls) }
                return true
            } catch (e: IOException) {
                if (e is HttpFailure && (e.status == 403 || e.status == 404)) {
                    updateHistory { it.copy(nestedUnavailable = true) }
                    return false
                }
            } catch (_: JSONException) {
            }
            val lastTurn = state.value.history?.isLastTurn(read.messageId) == true
            val wait = nestedRetryDelays.getOrNull(failures++)
            when {
                wait != null && lastTurn -> withTimeoutOrNull(wait) { retries.first { it != retry } }
                wait != null -> delay(wait)
                lastTurn -> {
                    retries.first { it != retry }
                    failures = 0
                }
                else -> return true
            }
        }
    }

    private fun updateHistory(change: (ConversationState) -> ConversationState) =
        state.update { view -> view.history?.let { view.copy(history = change(it)) } ?: view }
}
