package com.coder.agents.alerts

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import com.coder.agents.R

/** Off by default like the web's (utils/chime.ts). */
internal const val completionSoundKey = "completion_sound"

// Android stops a player that nothing refers to.
private val playing = mutableSetOf<MediaPlayer>()

/** The web's chime at its volume. As a notification sound it follows silent mode and Do Not Disturb. */
internal fun playChime(context: Context) {
    val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
    val session = context.getSystemService(AudioManager::class.java).generateAudioSessionId()
    MediaPlayer.create(context, R.raw.chime, attributes, session)?.run {
        setVolume(0.5f, 0.5f)
        // An error ends here too.
        setOnCompletionListener {
            playing.remove(this)
            release()
        }
        playing.add(this)
        start()
    }
}
