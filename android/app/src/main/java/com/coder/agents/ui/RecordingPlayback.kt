package com.coder.agents.ui

import android.media.MediaPlayer
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.MediaController
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.ui.theme.CoderTheme
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withContext

@Composable
internal fun RecordingPlayback(feed: ConversationFeed, id: String, expired: () -> Unit, dismiss: () -> Unit) {
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    if (!lifecycle.isAtLeast(Lifecycle.State.RESUMED)) return
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = CoderTheme.colors.surfacePrimary, contentColor = CoderTheme.colors.contentPrimary) {
            Column(Modifier.safeDrawingPadding()) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(dismiss) { Text(stringResource(R.string.back)) }
                    Text(stringResource(R.string.recording_playback), style = CoderTheme.type.barTitle)
                }
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    if (id in LocalEvictedFiles.current) Text(stringResource(R.string.recording_expired))
                    else RecordingPlayer(feed, id, expired)
                }
            }
        }
    }
}

@Composable
private fun RecordingPlayer(feed: ConversationFeed, id: String, expired: () -> Unit) {
    val cache = LocalContext.current.cacheDir
    var player by remember { mutableStateOf<MediaPlayer?>(null) }
    var error by remember { mutableStateOf<Int?>(null) }
    val onExpired by rememberUpdatedState(expired)
    LaunchedEffect(feed, id) {
        val media = MediaPlayer()
        try {
            media.loadPrivateRecording(cache, feed, id)
            media.setOnErrorListener { _, _, _ -> error = R.string.recording_unavailable; true }
            media.setOnPreparedListener {
                if (it.videoWidth > 0 && it.videoHeight > 0) player = it else error = R.string.recording_unavailable
            }
            media.prepareAsync()
            awaitCancellation()
        } catch (_: SessionExpired) {
            onExpired()
        } catch (failure: HttpFailure) {
            error = if (failure.status == 404) R.string.recording_expired else R.string.recording_unavailable
        } catch (_: IOException) {
            error = R.string.recording_unavailable
        } catch (_: IllegalArgumentException) {
            error = R.string.recording_unavailable
        } finally {
            player = null
            media.release()
        }
    }
    val ready = player
    val failure = error
    when {
        failure != null -> Text(stringResource(failure))
        ready == null -> CoderSpinner()
        else -> RecordingSurface(ready) { player?.setDisplay(null) }
    }
}

private suspend fun MediaPlayer.loadPrivateRecording(cache: File, feed: ConversationFeed, id: String) =
    withContext(Dispatchers.IO) {
        val file = File.createTempFile("recording", ".mp4", cache)
        file.inputStream().use { source ->
            file.outputStream().use { sink ->
                if (!file.delete()) throw IOException()
                feed.recording(id, sink)
            }
            setDataSource(source.fd)
        }
    }

@Composable
private fun RecordingSurface(player: MediaPlayer, detach: () -> Unit) {
    val ratio = remember(player) { player.videoWidth.toFloat() / player.videoHeight }
    AndroidView(modifier = Modifier.aspectRatio(ratio), factory = { context ->
        SurfaceView(context).apply {
            val controls = MediaController(context)
            controls.setMediaPlayer(PlaybackControls(player))
            controls.setAnchorView(this)
            setOnClickListener { if (controls.isShowing) controls.hide() else controls.show() }
            holder.addCallback(object : SurfaceHolder.Callback {
                override fun surfaceCreated(holder: SurfaceHolder) {
                    player.setDisplay(holder)
                    player.seekTo(0)
                    controls.show(0)
                }
                override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
                override fun surfaceDestroyed(holder: SurfaceHolder) {
                    controls.hide()
                    detach()
                }
            })
            player.setOnSeekCompleteListener { if (controls.isShowing && !it.isPlaying) controls.show(0) }
            player.setOnCompletionListener { if (isAttachedToWindow) controls.show(0) }
        }
    })
}

private class PlaybackControls(private val player: MediaPlayer) : MediaController.MediaPlayerControl {
    override fun start() = player.start()
    override fun pause() = player.pause()
    override fun getDuration() = player.duration
    override fun getCurrentPosition() = player.currentPosition
    override fun seekTo(position: Int) = player.seekTo(position.toLong(), MediaPlayer.SEEK_CLOSEST)
    override fun isPlaying() = player.isPlaying
    override fun getBufferPercentage() = 100
    override fun canPause() = true
    override fun canSeekBackward() = true
    override fun canSeekForward() = true
    override fun getAudioSessionId() = player.audioSessionId
}
