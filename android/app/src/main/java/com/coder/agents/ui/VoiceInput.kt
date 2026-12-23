package com.coder.agents.ui

import android.Manifest
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.coder.agents.R
import com.coder.agents.conversation.ComposerDraft
import java.util.Locale

internal fun ComposerDraft.dictated(words: String): ComposerDraft {
    val gap = if (words.isNotEmpty() && text.lastOrNull()?.isWhitespace() == false) " " else ""
    return copy(text = text + gap + words)
}

internal fun recognizeIntent(): Intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
    .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
    .putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
    .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
    .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)

internal fun Context.openAppSettings() = startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
    "package:$packageName".toUri()))

private class Dictation {
    var original: ComposerDraft? = null
        private set
    var preview by mutableStateOf<ComposerDraft?>(null)
        private set
    var finalized by mutableStateOf(false)
        private set
    var error by mutableStateOf<Int?>(null)
    private var recognizer: SpeechRecognizer? = null

    fun cancel() {
        val active = recognizer
        recognizer = null
        active?.cancel()
        active?.destroy()
        preview = null
        original = null
        finalized = false
    }

    fun fail(denied: Boolean) {
        cancel()
        error = if (denied) R.string.voice_denied else R.string.voice_failed
    }

    fun start(context: Context, draft: ComposerDraft) {
        cancel()
        error = null
        original = draft
        preview = draft
        try {
            val active = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            recognizer = active
            active.setRecognitionListener(object : RecognitionListener {
                override fun onPartialResults(results: Bundle?) {
                    if (recognizer !== active) return
                    val words = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: return
                    preview = draft.dictated(words)
                }

                override fun onResults(results: Bundle?) {
                    if (recognizer !== active) return
                    onPartialResults(results)
                    recognizer = null
                    active.destroy()
                    if (preview == draft) fail(false) else finalized = true
                }

                override fun onError(error: Int) {
                    if (recognizer === active) fail(error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS)
                }

                override fun onBeginningOfSpeech() = Unit
                override fun onBufferReceived(buffer: ByteArray?) = Unit
                override fun onEndOfSpeech() = Unit
                override fun onEvent(eventType: Int, params: Bundle?) = Unit
                override fun onReadyForSpeech(params: Bundle?) = Unit
                override fun onRmsChanged(rmsdB: Float) = Unit
            })
            active.startListening(recognizeIntent())
        } catch (_: SecurityException) {
            fail(true)
        } catch (_: UnsupportedOperationException) {
            fail(false)
        }
    }
}

internal class VoiceInput(
    val preview: ComposerDraft?,
    val partial: Boolean,
    val error: Int?,
    val start: (() -> Unit)?,
    val cancel: () -> Unit,
    val accept: () -> Unit,
)

@Composable
internal fun rememberVoiceInput(
    draft: ComposerDraft,
    enabled: Boolean,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
): VoiceInput {
    val context = LocalContext.current
    val activity = LocalActivity.current
    val available = remember(context) { SpeechRecognizer.isOnDeviceRecognitionAvailable(context) }
    val voice = remember { Dictation() }
    var permanentlyDenied by rememberSaveable { mutableStateOf(false) }
    val mic = Manifest.permission.RECORD_AUDIO
    LifecycleResumeEffect(voice) { onPauseOrDispose { voice.cancel() } }
    val permission = rememberLauncherForActivityResult(RequestPermission()) { granted ->
        permanentlyDenied = !granted && activity?.shouldShowRequestPermissionRationale(mic) == false
        if (enabled && draft.empty) {
            if (granted) voice.start(context, draft) else voice.fail(true)
        }
    }
    val preview = voice.preview?.takeIf { enabled && draft == voice.original }
    if (preview == null && voice.preview != null) SideEffect { voice.cancel() }
    if (!draft.empty && voice.error != null) SideEffect { voice.error = null }
    BackHandler(enabled = preview != null, onBack = voice::cancel)
    fun start() {
        if (permanentlyDenied && context.checkSelfPermission(mic) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            context.openAppSettings()
        } else permission.launch(mic)
    }
    return VoiceInput(preview, preview != null && !voice.finalized, voice.error,
        if (enabled && available) ::start else null, voice::cancel) {
        if (preview != null) edit { if (it == draft) preview else it }
        voice.cancel()
    }
}
