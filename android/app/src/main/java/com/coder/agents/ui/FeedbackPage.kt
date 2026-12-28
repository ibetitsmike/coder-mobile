package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.retain.RetainedEffect
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.coder.agents.R
import com.coder.agents.feedback.FeedbackFacts
import com.coder.agents.feedback.deleteOldPictures
import com.coder.agents.feedback.feedbackBody
import com.coder.agents.feedback.feedbackFactLines
import com.coder.agents.feedback.feedbackFacts
import com.coder.agents.feedback.feedbackMail
import com.coder.agents.feedback.feedbackPicture
import com.coder.agents.ui.theme.CoderTheme
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class FeedbackPictureState(
    initialPath: String? = null,
    initialGivenAway: Boolean = false,
) {
    var path by mutableStateOf(initialPath)
        private set
    var givenAway by mutableStateOf(initialGivenAway)
        private set
    var preparing by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var preparation: Job? = null
    private var revision = 0L
    private var closed = false

    fun prepare(block: suspend () -> File) {
        if (closed) return
        clear()
        val current = ++revision
        preparing = true
        preparation = scope.launch {
            var prepared: File? = null
            try {
                val file = withContext(Dispatchers.IO) {
                    block().also { prepared = it }
                }
                if (current == revision) {
                    path = file.absolutePath
                    givenAway = false
                } else {
                    deletePicture(file)
                }
            } catch (error: CancellationException) {
                prepared?.let { deletePicture(it) }
                throw error
            } catch (_: Exception) {
                prepared?.let { deletePicture(it) }
                if (current == revision) failed = true
            } finally {
                if (current != revision) prepared?.let { deletePicture(it) }
                if (current == revision) {
                    preparing = false
                    preparation = null
                }
            }
        }
    }

    fun markGivenAway() {
        givenAway = true
    }

    fun fail() {
        failed = true
    }

    fun clear() {
        val oldPath = path
        val keep = givenAway
        revision++
        preparation?.cancel()
        preparation = null
        preparing = false
        path = null
        givenAway = false
        failed = false
        if (oldPath != null && !keep) deletePicture(File(oldPath))
    }

    fun close() {
        if (closed) return
        closed = true
        clear()
        scope.cancel()
    }

    private fun deletePicture(file: File) {
        val folder = file.parentFile
        if (folder?.parentFile?.name == "feedback") folder.deleteRecursively() else file.delete()
    }
}

@Composable
internal fun FeedbackPage(
    address: String,
    onBack: () -> Unit,
    facts: FeedbackFacts = feedbackFacts(),
    startMail: ((Intent) -> Unit)? = null,
    initialText: String = "",
    mailUnavailable: Boolean = false,
) {
    val context = LocalContext.current
    val application = context.applicationContext
    var text by rememberSaveable { mutableStateOf(initialText) }
    var savedPath by rememberSaveable { mutableStateOf<String?>(null) }
    var savedGivenAway by rememberSaveable { mutableStateOf(false) }
    val pictureState = retain {
        FeedbackPictureState(savedPath, savedGivenAway)
    }
    var noMail by rememberSaveable { mutableStateOf(mailUnavailable) }
    val body = feedbackBody(text, facts)
    val subject = stringResource(R.string.feedback_subject)
    val copyAddressLabel = stringResource(R.string.feedback_copy_address)
    val copyTextLabel = stringResource(R.string.feedback_copy_text)
    val picture = pictureState.path?.let(::File)?.takeIf { it.isFile }
    val launchMail: (Intent) -> Unit = startMail ?: { intent -> context.startActivity(intent) }

    SideEffect {
        savedPath = pictureState.path
        savedGivenAway = pictureState.givenAway
    }
    RetainedEffect(pictureState) {
        onRetire { pictureState.close() }
    }
    LaunchedEffect(pictureState) {
        val keep = pictureState.path?.let(::File)
        withContext(Dispatchers.IO) {
            deleteOldPictures(File(application.cacheDir, "feedback"), keep, System.currentTimeMillis())
        }
    }
    LaunchedEffect(pictureState.path) {
        val path = pictureState.path ?: return@LaunchedEffect
        if (!withContext(Dispatchers.IO) { File(path).isFile }) pictureState.clear()
    }
    val preview by produceState<ImageBitmap?>(null, pictureState.path) {
        val path = pictureState.path
        value = path?.let(::File)?.takeIf { it.isFile }?.let { file ->
            withContext(Dispatchers.IO) { BitmapFactory.decodeFile(file.absolutePath) }?.asImageBitmap()
        }
    }

    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { source ->
        if (source == null) return@rememberLauncherForActivityResult
        pictureState.prepare { application.feedbackPicture(source) }
    }

    fun removePicture() {
        pictureState.clear()
    }

    fun back() {
        pictureState.close()
        onBack()
    }

    BackHandler(onBack = ::back)
    SettingsPage(R.string.feedback_title, ::back) {
        OutlinedTextField(
            value = text,
            onValueChange = { text = it },
            modifier = Modifier.fillMaxWidth().heightIn(min = 140.dp),
            minLines = 4,
            maxLines = 8,
            placeholder = { Text(stringResource(R.string.feedback_placeholder)) },
            shape = RoundedCornerShape(8.dp),
        )
        CoderButton(stringResource(R.string.feedback_add_picture), {
            try {
                picker.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly))
            } catch (_: ActivityNotFoundException) {
                pictureState.fail()
            }
        }, outlined = true, enabled = !pictureState.preparing)
        if (pictureState.preparing) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CoderSpinner() }
        }
        if (pictureState.failed) {
            Text(stringResource(R.string.feedback_picture_error), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentDestructive)
        }
        picture?.let {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                preview?.let { image ->
                    Image(image, contentDescription = stringResource(R.string.feedback_picture_preview),
                        modifier = Modifier.size(72.dp).clip(RoundedCornerShape(8.dp)), contentScale = ContentScale.Crop)
                }
                TextButton(onClick = ::removePicture) { Text(stringResource(R.string.feedback_remove_picture)) }
            }
        }
        Text(stringResource(R.string.feedback_adds), style = CoderTheme.type.label,
            color = CoderTheme.colors.contentSecondary)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            feedbackFactLines(facts).forEach { line ->
                Text(line, style = CoderTheme.type.bodySmall)
            }
        }
        Text(stringResource(R.string.feedback_privacy), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        CoderButton(stringResource(R.string.feedback_continue), {
            val file = pictureState.path?.let(::File)?.takeIf { it.isFile }
            val uri = file?.let { FileProvider.getUriForFile(application, "${application.packageName}.camera", it) }
            val intent = feedbackMail(address, subject, body, uri)
            try {
                noMail = false
                launchMail(intent)
                if (file != null) {
                    pictureState.markGivenAway()
                    savedPath = file.absolutePath
                    savedGivenAway = true
                }
            } catch (_: ActivityNotFoundException) {
                noMail = true
            }
        }, enabled = text.isNotBlank() && !pictureState.preparing)
        Text(stringResource(R.string.feedback_send_elsewhere), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        if (noMail) {
            Text(stringResource(R.string.feedback_no_mail), style = CoderTheme.type.body,
                color = CoderTheme.colors.contentDestructive)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = {
                    context.copySensitive(copyAddressLabel, address)
                }) { Text(copyAddressLabel) }
                TextButton(onClick = {
                    context.copySensitive(copyTextLabel, body)
                }) { Text(copyTextLabel) }
            }
        }
    }
}
