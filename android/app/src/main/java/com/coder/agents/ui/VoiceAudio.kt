package com.coder.agents.ui

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Resources
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import com.coder.agents.conversation.Hearing
import com.coder.agents.conversation.MicException
import com.coder.agents.conversation.MicFailure
import com.coder.agents.conversation.Speech
import com.coder.agents.conversation.VoiceMode
import com.coder.agents.conversation.VoiceSettings
import com.coder.agents.conversation.VoiceText
import java.util.Locale
import kotlin.coroutines.resume
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine

internal class ResourceText(private val resources: Resources) : VoiceText {
    override fun text(id: Int, vararg args: Any): String = resources.getString(id, *args)
    override fun count(id: Int, count: Int): String = resources.getQuantityString(id, count, count)
}

private sealed interface Heard {
    data class Words(val text: String) : Heard
    data object Silence : Heard
    data class Failed(val error: Int) : Heard
}

// A recognizer ends after each phrase and after a silence, so a recording
// starts it again until it is cancelled.
internal class DeviceHearing(private val context: Context) : Hearing {
    override suspend fun record(level: (Float) -> Unit, heard: (String) -> Unit) {
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            throw MicException(MicFailure.Denied)
        }
        val recognizer = try {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        } catch (_: UnsupportedOperationException) {
            throw MicException(MicFailure.Failed)
        }
        var said = ""
        var failures = 0
        fun all(words: String) = if (said.isEmpty() || words.isBlank()) said + words.trim() else "$said ${words.trim()}"
        try {
            while (true) {
                val started = SystemClock.elapsedRealtime()
                val phrase = recognizer.phrase(level) { heard(all(it)) }
                if (phrase is Heard.Words) {
                    said = all(phrase.text)
                    heard(said)
                    failures = 0
                    continue
                }
                when ((phrase as? Heard.Failed)?.error) {
                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> throw MicException(MicFailure.Denied)
                    SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> {
                        recognizer.triggerModelDownload(recognizeIntent())
                        throw MicException(MicFailure.NoLanguage)
                    }
                }
                // A silence takes seconds. An instant one is a recognizer that cannot listen.
                if (phrase is Heard.Silence && SystemClock.elapsedRealtime() - started > 500) failures = 0
                else {
                    if (++failures == 5) throw MicException(MicFailure.Failed)
                    delay(300)
                }
            }
        } finally {
            recognizer.destroy()
        }
    }

    private suspend fun SpeechRecognizer.phrase(level: (Float) -> Unit, partial: (String) -> Unit): Heard =
        suspendCancellableCoroutine { result ->
            fun words(results: Bundle?) = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            fun end(heard: Heard) {
                if (result.isActive) result.resume(heard)
            }
            setRecognitionListener(object : RecognitionListener {
                override fun onPartialResults(results: Bundle?) {
                    words(results).takeIf { it.isNotBlank() && result.isActive }?.let(partial)
                }

                override fun onResults(results: Bundle?) = words(results).let { end(if (it.isBlank()) Heard.Silence else Heard.Words(it)) }

                override fun onError(error: Int) = end(when (error) {
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> Heard.Silence
                    else -> Heard.Failed(error)
                })

                // From -2 dB in a quiet room to about 10 dB for speech.
                override fun onRmsChanged(rmsdB: Float) = level(((rmsdB + 2) / 12).coerceIn(0f, 1f))
                override fun onBeginningOfSpeech() = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() = Unit
                override fun onEvent(eventType: Int, params: Bundle?) = Unit
                override fun onReadyForSpeech(params: Bundle?) = Unit
            })
            startListening(recognizeIntent())
        }
}

/** Voices that never send text to a server, for the user's language. */
internal fun TextToSpeech.offlineVoices(locale: Locale = Locale.getDefault()): List<Voice> = voices.orEmpty()
    .filter { !it.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty() &&
        it.locale.language == locale.language }
    .sortedWith(compareBy({ it.locale.country != locale.country }, { it.locale.displayName }, { it.name }))

internal class DeviceSpeech(context: Context, var settings: VoiceSettings) : Speech {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val resolver = context.contentResolver
    private val ready = CompletableDeferred<Boolean>()
    private val engine = TextToSpeech(context.applicationContext) { ready.complete(it == TextToSpeech.SUCCESS) }
    private val sound = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private val tone = try {
        ToneGenerator(AudioManager.STREAM_MUSIC, 40)
    } catch (_: RuntimeException) {
        null
    }
    /** Another app took the sound. The recognizer can take it too, so this counts only while something is read. */
    var interrupted: () -> Unit = {}
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(sound)
        .setOnAudioFocusChangeListener {
            if (it == AudioManager.AUDIOFOCUS_LOSS || it == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) interrupted()
        }.build()

    /** Pauses other audio for as long as voice mode is open. */
    fun takeFocus() = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED

    suspend fun voices(): List<Voice> = if (ready.await()) engine.offlineVoices() else emptyList()

    override suspend fun speak(line: String): Boolean {
        val voices = voices()
        val voice = voices.firstOrNull { it.name == settings.voice } ?: voices.firstOrNull { it.name == engine.defaultVoice?.name }
            ?: voices.firstOrNull() ?: return false
        engine.setAudioAttributes(sound)
        engine.voice = voice
        engine.setSpeechRate(settings.speed ?: (Settings.Secure.getInt(resolver, Settings.Secure.TTS_DEFAULT_RATE, 100) / 100f))
        // A phone call keeps the sound.
        if (!takeFocus()) return true
        return line.chunked(TextToSpeech.getMaxSpeechInputLength()).all { read(it) }
    }

    private suspend fun read(text: String): Boolean = suspendCancellableCoroutine { result ->
        fun end(read: Boolean) {
            if (result.isActive) result.resume(read)
        }
        val id = System.nanoTime().toString()
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) = Unit
            override fun onDone(utteranceId: String?) {
                if (utteranceId == id) end(true)
            }

            @Suppress("OVERRIDE_DEPRECATION")
            override fun onError(utteranceId: String?) {
                if (utteranceId == id) end(false)
            }
        })
        result.invokeOnCancellation { engine.stop() }
        if (engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) != TextToSpeech.SUCCESS) end(false)
    }

    override fun earcon() {
        tone?.startTone(ToneGenerator.TONE_PROP_ACK, 180)
    }

    fun close() {
        engine.shutdown()
        tone?.release()
        audio.abandonAudioFocusRequest(focus)
    }
}

/** Runs [voice] with this device's microphone and speaker until it is cancelled. */
internal suspend fun Context.runVoice(voice: VoiceMode) {
    val speech = DeviceSpeech(this, voice.settings)
    val audio = getSystemService(AudioManager::class.java)
    val calls = AudioManager.OnModeChangedListener { if (it != AudioManager.MODE_NORMAL) voice.interrupt() }
    // Headphones were unplugged or a headset went out of reach.
    val unplugged = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = voice.stopSpeaking()
    }
    speech.interrupted = voice::stopSpeaking
    speech.takeFocus()
    audio.addOnModeChangedListener(mainExecutor, calls)
    registerReceiver(unplugged, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), Context.RECEIVER_NOT_EXPORTED)
    try {
        if (audio.mode != AudioManager.MODE_NORMAL) voice.interrupt()
        voice.run(speech)
    } finally {
        unregisterReceiver(unplugged)
        audio.removeOnModeChangedListener(calls)
        speech.close()
    }
}
