package com.coder.agents.terminal

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kotlin.math.roundToInt

private const val normalSize = 13f
private const val largestScaledSize = 22f

internal val terminalTextSizes = 8..32

/** The text size of every terminal on this device, in dp. It follows the system's font size until a pinch changes it (DECISIONS P104). */
internal class TerminalTextSize(private val prefs: SharedPreferences) {
    private var chosen by mutableIntStateOf(prefs.getInt("size", 0))

    fun dp(fontScale: Float): Float = if (chosen > 0) chosen.toFloat() else minOf(normalSize * fontScale, largestScaledSize)

    fun choose(size: Float, fontScale: Float) {
        val next = size.roundToInt().coerceIn(terminalTextSizes)
        if (next == dp(fontScale).roundToInt()) return
        chosen = next
        prefs.edit { putInt("size", next) }
    }

    companion object {
        private var shared: TerminalTextSize? = null

        fun of(context: Context): TerminalTextSize = shared
            ?: TerminalTextSize(context.applicationContext.getSharedPreferences("terminal", Context.MODE_PRIVATE)).also { shared = it }
    }
}
