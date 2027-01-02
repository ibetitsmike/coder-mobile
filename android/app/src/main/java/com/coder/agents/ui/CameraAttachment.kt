package com.coder.agents.ui

import android.content.Intent
import android.provider.MediaStore
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.TakePicture
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.coder.agents.R
import com.coder.agents.conversation.DraftFile
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun rememberCameraPicker(remaining: Int, onPhoto: (DraftFile) -> Unit): (() -> Unit)? {
    val context = LocalContext.current.applicationContext
    val available = remember(context) {
        Intent(MediaStore.ACTION_IMAGE_CAPTURE).resolveActivity(context.packageManager) != null
    }
    if (!available) return null
    val directory = remember(context) { File(context.cacheDir, "camera") }
    var pending by rememberSaveable { mutableStateOf<String?>(null) }
    // A killed process may never receive the camera result. Keep only an outstanding capture,
    // also one whose result arrives before this runs and clears pending.
    val outstanding = remember { pending }
    LaunchedEffect(directory) {
        withContext(Dispatchers.IO) {
            directory.listFiles()?.forEach { if (it.name != outstanding && it.name != pending) it.delete() }
        }
    }
    val scope = rememberCoroutineScope()
    val deliver by rememberUpdatedState(onPhoto)
    fun failed() = Toast.makeText(context, R.string.attach_failed_read, Toast.LENGTH_SHORT).show()
    val camera = rememberLauncherForActivityResult(TakePicture()) { success ->
        val name = pending ?: return@rememberLauncherForActivityResult
        pending = null
        val file = File(directory, name)
        scope.launch {
            try {
                if (!success) return@launch
                val photo = withContext(Dispatchers.IO) {
                    val uri = FileProvider.getUriForFile(context, "${context.packageName}.camera", file)
                    AttachmentFile(context.contentResolver, uri).snapshotImage(remaining)
                }
                if (photo == null) failed() else deliver(photo.copy(deferred = false))
            } catch (_: IOException) {
                failed()
            } catch (e: CancellationException) {
                throw e
            } catch (_: RuntimeException) {
                failed()
            } finally {
                file.delete()
            }
        }
    }
    return {
        if (pending == null) {
            try {
                directory.mkdirs()
                val file = File.createTempFile("photo-", ".jpg", directory)
                pending = file.name
                camera.launch(FileProvider.getUriForFile(context, "${context.packageName}.camera", file))
            } catch (_: IOException) {
                failed()
            } catch (_: RuntimeException) {
                pending?.let { File(directory, it).delete() }
                pending = null
                failed()
            }
        }
    }
}
