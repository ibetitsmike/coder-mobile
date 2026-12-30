package com.coder.agents.conversation

import com.coder.agents.auth.optionalRequest
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import org.json.JSONException
import org.json.JSONObject

private const val promptHistoryLimit = 500

internal fun ConversationRequests.prompts(): HttpUrl =
    chat.newBuilder().addPathSegment("prompts")
        .addQueryParameter("limit", promptHistoryLimit.toString()).build()

internal fun parsePrompts(body: String): List<String> {
    val rows = JSONObject(body).getJSONArray("prompts")
    return List(rows.length()) { index ->
        rows.getJSONObject(index).opt("text") as? String ?: throw JSONException("Invalid prompt text")
    }.filterNot { parseAnswerLine(it) != null }
}

internal data class CachedPrompts(val revision: Long, val fetched: Long, val texts: List<String>) {
    fun fresh(current: Long, now: Long) = revision == current && now - fetched in 0 until TimeUnit.SECONDS.toNanos(30)
}

/** The prompts the up arrow steps through, read again when the transcript has changed. */
internal class RecentPrompts(
    private val state: MutableStateFlow<ConversationView>,
    private val load: suspend () -> List<String>,
) {
    private val lock = Mutex()
    private var cached: CachedPrompts? = null
    // Only the up arrow uses the prompts; some on-screen keyboards have one too, and its first press loads them.
    private val ahead = MutableStateFlow(false)

    fun loadAhead(on: Boolean) { ahead.value = on }

    suspend fun forget() = lock.withLock { cached = null }

    suspend fun earlier(): List<String>? {
        val texts = read(revision(state.value) ?: return null)
        if (texts != null) ahead.value = true
        return texts
    }

    suspend fun observe() {
        state.map(::revision)
            .combine(ahead) { current, ahead -> current to ahead }
            .distinctUntilChanged()
            .collectLatest { (current, ahead) ->
                if (ahead && current != null) read(current)
                else lock.withLock {
                    if (current == null || cached?.revision != current) {
                        cached = null
                        show(current, emptyList())
                    }
                }
            }
    }

    private fun revision(view: ConversationView) = if (view.owned) view.history?.promptRevision else null

    private fun show(revision: Long?, texts: List<String>) = state.update { view ->
        if (revision(view) == revision) view.copy(prompts = texts) else view
    }

    private suspend fun read(current: Long): List<String>? = lock.withLock {
        val loaded = cached?.takeIf { it.fresh(current, System.nanoTime()) } ?: run {
            if (revision(state.value) != current) return@withLock null
            optionalRequest {
                val texts = load()
                CachedPrompts(current, System.nanoTime(), texts)
            }
        }
        if (revision(state.value) != current) return@withLock null
        cached = loaded
        show(current, loaded?.texts.orEmpty())
        loaded?.texts
    }
}

internal val ConversationView.promptHistory: List<String>?
    get() = prompts.takeIf { editable && composer.editing == null && composer.pending == null }

internal val ComposerDraft.canCyclePrompt get() = empty && skills.isEmpty()

internal sealed interface PromptCycle {
    val restore: String?
    val value: String?

    fun up(history: List<String>, draft: ComposerDraft): PromptCycle
    fun down(): PromptCycle
    fun escape(): PromptCycle

    private data class Idle(override val restore: String? = null) : PromptCycle {
        override val value: String? get() = null

        override fun up(history: List<String>, draft: ComposerDraft): PromptCycle {
            if (!draft.canCyclePrompt || history.isEmpty()) return this
            return Cycling(history.toList(), draft.text, 0)
        }

        override fun down(): PromptCycle = this

        override fun escape(): PromptCycle = this
    }

    private data class Cycling(
        val history: List<String>,
        val saved: String,
        val index: Int,
    ) : PromptCycle {
        override val value: String get() = history[index]
        override val restore: String? get() = null

        override fun up(history: List<String>, draft: ComposerDraft): PromptCycle {
            val next = minOf(index + 1, history.lastIndex)
            return if (next == index) this else copy(index = next)
        }

        override fun down(): PromptCycle {
            return if (index == 0) Idle(saved) else copy(index = index - 1)
        }

        override fun escape(): PromptCycle = Idle(saved)
    }

    companion object {
        internal val idle: PromptCycle = Idle()
    }
}
