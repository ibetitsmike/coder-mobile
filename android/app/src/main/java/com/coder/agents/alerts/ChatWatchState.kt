package com.coder.agents.alerts

import java.time.Instant

/** The chat watches on screen, including the delay before their last state becomes stale. */
internal class ChatWatchState {
    private var count = 0
    private var ended = false
    var stale = false
        private set

    val watching get() = count > 0

    /** Returns true when this watch starts again after no watch was running. */
    fun start(): Boolean {
        val restarted = count == 0
        count++
        ended = false
        stale = false
        return restarted
    }

    /** Returns the last watch's end time, or null while another window still watches. */
    fun end(now: Instant): Instant? {
        if (count == 0) return null
        count--
        if (count > 0) return null
        ended = true
        stale = false
        return now
    }

    /** Performs the delayed transition once, if no watch has started since the last end. */
    fun expire(): Boolean {
        if (count > 0 || !ended || stale) return false
        stale = true
        return true
    }
}
