package com.coder.agents.alerts

import android.os.SystemClock

internal enum class WaitingReadAction { Now, Later, Nothing }

internal data class WaitingReadDecision(val action: WaitingReadAction, val at: Long? = null)

internal class WaitingReadTiming(private val clock: () -> Long = SystemClock::elapsedRealtime) {
    private data class State(var windowStart: Long, var plannedAt: Long? = null)

    private val states = object : LinkedHashMap<String, State>(128, 0.75f, true) {
        override fun removeEldestEntry(eldest: Map.Entry<String, State>) = size > 1_000
    }

    fun update(
        chat: String,
        waiting: Boolean,
        live: Boolean,
        running: Boolean,
        changed: Boolean = false,
    ): WaitingReadDecision {
        if (!waiting || !running) {
            states.remove(chat)
            return WaitingReadDecision(WaitingReadAction.Nothing)
        }
        if (changed) {
            states[chat] = State(clock())
            return WaitingReadDecision(WaitingReadAction.Now)
        }
        if (!live) return WaitingReadDecision(WaitingReadAction.Nothing)
        val state = states[chat] ?: run {
            states[chat] = State(clock())
            return WaitingReadDecision(WaitingReadAction.Now)
        }
        val now = clock()
        val windowEnd = state.windowStart + 30_000
        if (now >= windowEnd) {
            states[chat] = State(now)
            return WaitingReadDecision(WaitingReadAction.Now)
        }
        val at = state.plannedAt ?: windowEnd.also { state.plannedAt = it }
        return WaitingReadDecision(WaitingReadAction.Later, at)
    }

    fun readStarted(chat: String) {
        states[chat] = State(clock())
    }

    fun isPlanned(chat: String, at: Long): Boolean = states[chat]?.plannedAt == at

    fun cancel(chat: String) {
        states.remove(chat)
    }

    fun clear() {
        states.clear()
    }
}
