package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.BitmapFactory
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.Image
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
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
import com.coder.agents.feedback.feedbackBody
import com.coder.agents.feedback.feedbackFactLines
import com.coder.agents.feedback.feedbackFacts
import com.coder.agents.feedback.feedbackMail
import com.coder.agents.feedback.feedbackPicture
import com.coder.agents.ui.theme.CoderTheme
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
    val activity = LocalActivity.current
    val scope = rememberCoroutineScope()
    var text by rememberSaveable { mutableStateOf(initialText) }
    var picturePath by rememberSaveable { mutableStateOf<String?>(null) }
    var preparing by remember { mutableStateOf(false) }
    var pictureFailed by remember { mutableStateOf(false) }
    var noMail by rememberSaveable { mutableStateOf(mailUnavailable) }
    val body = feedbackBody(text, facts)
    val subject = stringResource(R.string.feedback_subject)
    val copyAddressLabel = stringResource(R.string.feedback_copy_address)
    val copyTextLabel = stringResource(R.string.feedback_copy_text)
    val picture = picturePath?.let(::File)?.takeIf { it.isFile }
    val launchMail: (Intent) -> Unit = startMail ?: { intent -> context.startActivity(intent) }

    // Rotation keeps the cache. A real page exit, including another section, removes it.
    DisposableEffect(application, activity) {
        onDispose {
            if (activity?.isChangingConfigurations != true) {
                File(application.cacheDir, "feedback").deleteRecursively()
            }
        }
    }

    LaunchedEffect(picturePath) {
        val path = picturePath ?: return@LaunchedEffect
        if (!withContext(Dispatchers.IO) { File(path).isFile }) picturePath = null
    }
    val preview by produceState<ImageBitmap?>(null, picturePath) {
        val path = picturePath
        value = path?.let(::File)?.takeIf { it.isFile }?.let { file ->
            withContext(Dispatchers.IO) { BitmapFactory.decodeFile(file.absolutePath) }?.asImageBitmap()
        }
    }

    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { source ->
        if (source == null) return@rememberLauncherForActivityResult
        picturePath = null
        pictureFailed = false
        preparing = true
        scope.launch {
            try {
                val file = application.feedbackPicture(source)
                picturePath = file.absolutePath
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                withContext(Dispatchers.IO) { File(application.cacheDir, "feedback").deleteRecursively() }
                pictureFailed = true
            } finally {
                preparing = false
            }
        }
    }

    fun removePicture() {
        picturePath = null
        pictureFailed = false
        scope.launch {
            withContext(Dispatchers.IO) { File(application.cacheDir, "feedback").deleteRecursively() }
        }
    }

    SettingsPage(R.string.feedback_title, onBack) {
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
                pictureFailed = true
            }
        }, outlined = true, enabled = !preparing)
        if (preparing) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CoderSpinner() }
        }
        if (pictureFailed) {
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
            val file = picturePath?.let(::File)?.takeIf { it.isFile }
            val uri = file?.let { FileProvider.getUriForFile(application, "${application.packageName}.camera", it) }
            val intent = feedbackMail(address, subject, body, uri)
            try {
                noMail = false
                launchMail(intent)
            } catch (_: ActivityNotFoundException) {
                noMail = true
            }
        }, enabled = text.isNotBlank() && !preparing)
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
