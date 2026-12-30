package com.coder.agents.conversation

import java.util.concurrent.TimeUnit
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
