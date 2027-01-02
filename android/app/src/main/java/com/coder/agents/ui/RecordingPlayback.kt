package com.coder.agents.ui

import android.media.MediaPlayer
import android.os.ParcelFileDescriptor
import android.text.format.DateUtils
import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.conversation.ChatFiles
import com.coder.agents.ui.theme.CoderTheme
import java.io.File
import java.io.IOException
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

@Composable
internal fun RecordingPlayback(source: ChatFiles, id: String, dismiss: () -> Unit) {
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
                    else VideoPlayer(id, R.string.recording_expired, R.string.recording_unavailable) { cache ->
                        privateFile(cache) { source.recording(id, it) }
                    }
                }
            }
        }
    }
}

@Composable
internal fun VideoPlayer(key: Any, expired: Int, unavailable: Int, open: suspend (File) -> ParcelFileDescriptor) {
    val cache = LocalContext.current.cacheDir
    var player by remember { mutableStateOf<MediaPlayer?>(null) }
    var error by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(key) {
        val media = MediaPlayer()
        try {
            withContext(Dispatchers.IO) { open(cache).use { media.setDataSource(it.fileDescriptor) } }
            media.setOnErrorListener { _, _, _ -> error = unavailable; true }
            media.setOnPreparedListener {
                if (it.videoWidth > 0 && it.videoHeight > 0) player = it else error = unavailable
            }
            media.prepareAsync()
            awaitCancellation()
        } catch (failure: HttpFailure) {
            error = if (failure.status == 404) expired else unavailable
        } catch (_: IOException) {
            error = unavailable
        } catch (_: IllegalArgumentException) {
            error = unavailable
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
        else -> VideoSurface(ready) { player?.setDisplay(null) }
    }
}

@Composable
private fun VideoSurface(player: MediaPlayer, detach: () -> Unit) {
    val ratio = remember(player) { player.videoWidth.toFloat() / player.videoHeight }
    val duration = remember(player) { player.duration.coerceAtLeast(1) }
    var playing by remember(player) { mutableStateOf(false) }
    var position by remember(player) { mutableIntStateOf(0) }
    var seeking by remember(player) { mutableStateOf(false) }
    fun toggle() {
        if (playing) player.pause() else player.start()
        playing = !playing
    }
    LaunchedEffect(playing, seeking) {
        while (playing && !seeking) {
            position = player.currentPosition
            delay(100)
        }
    }
    val label = stringResource(if (playing) R.string.video_pause else R.string.video_play)
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            AndroidView(modifier = Modifier.aspectRatio(ratio).clickable(onClickLabel = label, onClick = ::toggle), factory = { context ->
                SurfaceView(context).apply {
                    holder.addCallback(object : SurfaceHolder.Callback {
                        override fun surfaceCreated(holder: SurfaceHolder) {
                            player.setDisplay(holder)
                            player.seekTo(0)
                        }
                        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
                        override fun surfaceDestroyed(holder: SurfaceHolder) = detach()
                    })
                    player.setOnCompletionListener {
                        playing = false
                        position = duration
                    }
                }
            }, update = { it.keepScreenOn = playing })
        }
        Row(Modifier.padding(start = 4.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(::toggle) {
                Icon(painterResource(if (playing) R.drawable.ic_pause else R.drawable.ic_start), label, Modifier.size(20.dp))
            }
            val seek = stringResource(R.string.video_position)
            val slider = remember(duration) { SliderState(position.toFloat(), trackRange = 0f..duration.toFloat()) }
            slider.value = position.toFloat()
            Slider(slider, {
                seeking = true
                position = it.roundToInt()
            }, Modifier.weight(1f).sliderName(seek), onValueChangeFinished = {
                player.seekTo(position.toLong(), MediaPlayer.SEEK_CLOSEST)
                seeking = false
            })
            Text(clock(position) + " / " + clock(duration), Modifier.padding(start = 12.dp), style = CoderTheme.type.caption,
                color = CoderTheme.colors.contentSecondary)
        }
    }
}

private fun clock(milliseconds: Int) = DateUtils.formatElapsedTime(milliseconds / 1000L)
