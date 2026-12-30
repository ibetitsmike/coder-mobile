package com.coder.agents.conversation

import android.content.SharedPreferences
import androidx.core.content.edit

/** How long a pause sends what was said. [Tap] waits for the Send button. */
internal enum class SendPause(val key: String, val millis: Long?) {
    One("1", 1000), OneAndAHalf("1.5", 1500), TwoAndAHalf("2.5", 2500), Tap("tap", null)
}

internal data class VoiceSettings(
    val pause: SendPause = SendPause.OneAndAHalf,
    /** An engine voice's name. Null is the language's default. */
    val voice: String? = null,
    /** Null keeps the speech rate from Android's settings. */
    val speed: Float? = null,
    val steps: Boolean = false,
) {
    fun save(prefs: SharedPreferences) = prefs.edit {
        putString(PAUSE, pause.key)
        putString(VOICE, voice)
        if (speed == null) remove(SPEED) else putFloat(SPEED, speed)
        putBoolean(STEPS, steps)
    }

    companion object {
        internal const val PAUSE = "voice.pause"
        internal const val VOICE = "voice.voice"
        internal const val SPEED = "voice.speed"
        internal const val STEPS = "voice.steps"
        val speeds = listOf(0.75f, null, 1.25f, 1.5f, 2f)

        fun load(prefs: SharedPreferences) = VoiceSettings(
            pause = SendPause.entries.firstOrNull { it.key == prefs.getString(PAUSE, null) } ?: SendPause.OneAndAHalf,
            voice = prefs.getString(VOICE, null),
            speed = if (prefs.contains(SPEED)) prefs.getFloat(SPEED, 1f) else null,
            steps = prefs.getBoolean(STEPS, false),
        )
    }
}
