package com.coder.agents.ui

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.annotation.StringRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal class AttachmentPicker(val files: () -> Unit, val photos: () -> Unit, val camera: (() -> Unit)?)

@Composable
internal fun rememberFilePicker(
    enabled: Boolean,
    files: List<DraftFile>,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
    upload: suspend (DraftFile) -> Unit,
    onExpired: () -> Unit,
): AttachmentPicker {
    val resolver = LocalContext.current.applicationContext.contentResolver
    var selected by remember { mutableStateOf(emptyList<Uri>()) }
    val picker = rememberLauncherForActivityResult(OpenMultipleDocuments()) { selected = it }
    val photos = rememberLauncherForActivityResult(PickMultipleVisualMedia()) { selected = it }
    var captured by remember { mutableStateOf<DraftFile?>(null) }
    val camera = rememberCameraPicker(chatFileLimit - files.sharedBytes()) { captured = it }
    LaunchedEffect(enabled, selected, captured) {
        if (!enabled || selected.isEmpty() && captured == null) return@LaunchedEffect
        val picked = selected.filter { it.scheme == ContentResolver.SCHEME_CONTENT }.map { DraftFile(AttachmentFile(resolver, it)) }
        val additions = picked + listOfNotNull(captured)
        edit { it.copy(files = it.files + additions) }
        selected = emptyList()
        captured = null
    }
    for (file in files) if (file.uploading) key(file.source) {
        LaunchedEffect(file.source) {
            try {
                upload(file)
            } catch (_: SessionExpired) {
                onExpired()
            }
        }
    }
    return AttachmentPicker(
        files = { picker.launch(arrayOf("*/*")) },
        photos = { photos.launch(PickVisualMediaRequest(PickVisualMedia.ImageOnly)) },
        camera = camera,
    )
}

internal fun Context.warnSkipped(files: List<DraftFile>) {
    val skipped = files.filter { it.issue != null }
    if (skipped.isEmpty()) return
    val message = skipped.groupBy { it.workspace }.entries.joinToString("\n") { (workspace, group) ->
        val label = if (workspace) R.plurals.attach_workspace_skipped else R.plurals.attach_skipped
        resources.getQuantityString(label, group.size, group.size)
    }
    Toast.makeText(this, message, Toast.LENGTH_LONG).show()
}

@Composable
internal fun Attachments(
    files: List<DraftFile>,
    creating: Boolean,
    enabled: Boolean,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
) {
    if (files.isEmpty()) return
    var preview by remember { mutableStateOf<LocalFile?>(null) }
    LazyRow(contentPadding = PaddingValues(start = 12.dp, top = 8.dp, end = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(files) { file ->
            AttachmentChip(file, creating, enabled, onPreview = { preview = file.source },
                retry = { edit { it.replace(file, DraftFile(file.source)) } }, remove = { edit { it.replace(file, null) } })
        }
    }
    if (preview == null) return
    val file = files.find { it.source === preview } ?: return
    AttachmentPreview(file, dismiss = { preview = null }, inline = { text ->
        edit { it.replace(file, null).copy(text = it.text + text) }
        preview = null
    })
}

@Composable
private fun AttachmentChip(
    file: DraftFile,
    creating: Boolean,
    enabled: Boolean,
    onPreview: () -> Unit,
    retry: () -> Unit,
    remove: () -> Unit,
) {
    val name = file.info?.name ?: "file"
    val media = file.info?.media.orEmpty()
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val canPreview = file.source != null && !file.workspace && (media.rasterImage || media.previewText)
    val view = stringResource(R.string.attach_view, name)
    val button = if (canPreview) Modifier.clickable(enabled, role = Role.Button, onClick = onPreview)
        .semantics { contentDescription = view } else Modifier
    val shape = RoundedCornerShape(8.dp)
    val image = media.rasterImage && !file.workspace
    val error = file.issue?.label(creating)
    val note = if (file.result is UploadedFile.Workspace) stringResource(R.string.attach_workspace_remove) else null
    Column(Modifier.widthIn(max = 206.dp)) {
        Box {
            val size = if (image || file.info == null) Modifier.size(56.dp) else Modifier.heightIn(min = 56.dp)
            Box(size.clip(shape).background(colors.surfaceTertiary)
                .border(1.dp, if (error == null) colors.borderSecondary else colors.contentDestructive, shape)
                .then(button), contentAlignment = Alignment.Center) {
                when {
                    file.source == null && file.result is UploadedFile.Chat ->
                        ChatFileCard(ChatAttachment(name, media, file.result.id), draft = file, enabled = enabled)
                    image && file.source != null -> Picture(file.source, thumbnail = true)
                    file.info != null -> Column(Modifier.padding(start = 10.dp, end = 20.dp, top = 6.dp, bottom = 6.dp)) {
                        Text(name, style = type.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (file.workspace) Text(stringResource(when {
                            file.deferred -> R.string.attach_deferred
                            file.uploading -> R.string.attach_workspace_progress
                            else -> R.string.attach_workspace_ready
                        }), style = type.caption, color = colors.contentSecondary)
                    }
                }
                if (file.uploading) Box(Modifier.matchParentSize().background(colors.surfacePrimary.copy(alpha = 0.5f)),
                    contentAlignment = Alignment.Center) { CoderSpinner(16.dp) }
            }
            Box(Modifier.align(Alignment.TopEnd).offset(x = 6.dp, y = (-6).dp).size(20.dp)
                .clip(CircleShape).background(colors.surfaceInvert).clickable(enabled, role = Role.Button, onClick = remove)
                .semantics { if (note != null) stateDescription = note }, contentAlignment = Alignment.Center) {
                Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.attach_remove, name),
                    Modifier.size(12.dp), tint = colors.contentInvert)
            }
        }
        if (error != null) {
            val label = stringResource(R.string.attach_error)
            Text(error, style = type.caption, color = colors.contentDestructive,
                modifier = Modifier.semantics { contentDescription = label; liveRegion = LiveRegionMode.Polite })
            if (file.issue is UploadIssue.Failed || file.issue == UploadIssue.NoWorkspace) {
                TextButton(retry, enabled = enabled) { Text(stringResource(R.string.chat_retry)) }
            }
        }
    }
}

@Composable
private fun UploadIssue.label(creating: Boolean): String = when (this) {
    UploadIssue.NoWorkspace -> stringResource(if (creating) R.string.attach_select_workspace else R.string.attach_no_workspace)
    is UploadIssue.TooLarge -> if (budget == null) stringResource(R.string.attach_large, bytes / 1048576.0) else {
        val name = providerLabelResource(provider)?.let { stringResource(it) }
            ?: provider.orEmpty().trim().lowercase().replaceFirstChar { it.uppercase() }
        stringResource(R.string.attach_budget, name, bytes / 1048576.0, budget / 1048576.0)
    }
    is UploadIssue.Failed -> listOfNotNull(message ?: stringResource(R.string.attach_failed), detail).joinToString("\n")
}

@StringRes
internal fun providerLabelResource(provider: String?): Int? = when (provider?.trim()?.lowercase()) {
    null, "" -> R.string.attach_default_provider
    "openai" -> R.string.attach_provider_openai
    "anthropic" -> R.string.attach_provider_anthropic
    "azure" -> R.string.attach_provider_azure
    "bedrock" -> R.string.attach_provider_bedrock
    "google" -> R.string.attach_provider_google
    "openai-compat", "openai-compatible", "openai_compatible" -> R.string.attach_provider_compatible
    "openrouter" -> R.string.attach_provider_openrouter
    "vercel" -> R.string.attach_provider_vercel
    else -> null
}

@Composable
private fun AttachmentPreview(file: DraftFile, dismiss: () -> Unit, inline: (String) -> Unit) {
    val source = file.source ?: return
    val plain = file.info?.media?.previewText == true
    var text by remember(file.source) { mutableStateOf<String?>(null) }
    var failed by remember(file.source) { mutableStateOf(false) }
    LaunchedEffect(file.source) {
        if (plain) {
            text = readPreview { source.readBounded()?.decodeToString() }
            failed = text == null
        }
    }
    AlertDialog(onDismissRequest = dismiss, title = { Text(file.info?.name.orEmpty(), style = CoderTheme.type.heading) },
        text = {
            when {
                !plain -> Picture(source, thumbnail = false)
                failed -> Text(stringResource(R.string.attach_failed_read))
                text == null -> CoderSpinner()
                else -> AttachmentText(text.orEmpty())
            }
        }, confirmButton = {
            text?.let { body -> TextButton({ inline(body) }) { Text(stringResource(R.string.attach_inline)) } }
        }, dismissButton = { TextButton(dismiss) { Text(stringResource(R.string.back)) } })
}

@Composable
internal fun AttachmentText(body: String) {
    LazyColumn {
        items((body.length + 4095) / 4096) { index ->
            fun boundary(at: Int) = when {
                at >= body.length -> body.length
                body[at].isLowSurrogate() -> at - 1
                else -> at
            }
            Text(body.substring(boundary(index * 4096), boundary((index + 1) * 4096)))
        }
    }
}

@Composable
private fun Picture(source: LocalFile, thumbnail: Boolean) {
    var failed by remember(source) { mutableStateOf(false) }
    val bitmap by produceState<android.graphics.Bitmap?>(null, source, thumbnail) {
        value = readPreview { (source as? ImageFile)?.bitmap(if (thumbnail) 128 else 2048) }
        failed = value == null
    }
    if (failed && !thumbnail) Text(stringResource(R.string.attach_failed_read))
    bitmap?.let { Image(it.asImageBitmap(), null, if (thumbnail) Modifier.fillMaxSize() else Modifier.fillMaxWidth(),
        contentScale = if (thumbnail) ContentScale.Crop else ContentScale.Fit) }
}

private suspend fun <T> readPreview(load: () -> T?): T? = withContext(Dispatchers.IO) {
    try {
        load()
    } catch (_: IOException) {
        null
    } catch (_: SecurityException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }
}
