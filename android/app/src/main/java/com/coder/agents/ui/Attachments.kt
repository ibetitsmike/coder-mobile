package com.coder.agents.ui

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.text.format.Formatter
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.keepScreenOn
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme

internal class AttachmentPicker(val files: () -> Unit, val photos: () -> Unit, val camera: (() -> Unit)?)

@Composable
internal fun rememberFilePicker(
    enabled: Boolean,
    files: List<DraftFile>,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
    upload: suspend (DraftFile) -> Unit,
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
            upload(file)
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
    // The composer explains files that wait for the workspace, so they show no problem of their own.
    waits: Boolean,
    edit: ((ComposerDraft) -> ComposerDraft) -> Unit,
) {
    if (files.isEmpty()) return
    val shown = files.map { file -> key(file.source ?: file.result) { viewerFile(file, edit) } }
    val open = rememberFileOpener()
    LazyRow(contentPadding = PaddingValues(start = 12.dp, top = 8.dp, end = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        itemsIndexed(files) { index, file ->
            AttachmentChip(if (waits && file.issue == UploadIssue.NoWorkspace) file.copy(issue = null, deferred = true) else file,
                shown[index], creating, enabled,
                onPreview = { shown[index]?.let { open(shown.filterNotNull().filter { row -> row !is WorkspaceViewerFile }, it) } },
                retry = { edit { it.replace(file, DraftFile(file.source)) } }, remove = { edit { it.replace(file, null) } })
        }
    }
}

@Composable
private fun viewerFile(file: DraftFile, edit: ((ComposerDraft) -> ComposerDraft) -> Unit): ViewerFile? {
    val cache = LocalContext.current.cacheDir
    val storedFile = rememberStoredFile()
    val current by rememberUpdatedState(file)
    val change by rememberUpdatedState(edit)
    val source = file.source
    val info = file.info
    val stored = (file.result as? UploadedFile.Chat)?.id?.takeIf { source == null }
    return remember(source, info, stored, storedFile) {
        val inline = { text: String ->
            val draft = current
            change { if (it.files.none { row -> row.sameFile(draft) }) it else it.replace(draft, null).copy(text = it.text + text) }
        }
        val attachment = ChatAttachment(info?.name ?: "file", info?.media.orEmpty(), stored)
        when {
            stored != null -> storedFile?.invoke(attachment, inline)
            source != null && info != null -> LocalViewerFile(source, info, attachment.badge, cache, inline)
            file.result is UploadedFile.Workspace -> WorkspaceViewerFile(info?.name, info?.media.orEmpty(), attachment.badge)
            else -> null
        }
    }
}

@Composable
private fun AttachmentChip(
    file: DraftFile,
    shown: ViewerFile?,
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
    val view = stringResource(R.string.attach_view, name)
    val viewable = shown != null && shown !is WorkspaceViewerFile && media.viewable && !shown.expired
    val button = if (viewable) Modifier.clickable(enabled, role = Role.Button, onClick = onPreview)
        .semantics { contentDescription = view } else Modifier
    val shape = RoundedCornerShape(8.dp)
    val error = file.issue?.label(creating)
    val note = if (file.result is UploadedFile.Workspace) stringResource(R.string.attach_workspace_remove) else null
    Column(Modifier.widthIn(max = 206.dp)) {
        Box {
            Box(Modifier.heightIn(min = 56.dp).widthIn(min = 56.dp).clip(shape).background(colors.surfaceTertiary)
                .border(1.dp, if (error == null) colors.borderSecondary else colors.contentDestructive, shape)
                .then(button), contentAlignment = Alignment.Center) {
                val preview = if (shown == null) FilePreview() else rememberPreview(shown, thumbnail = true)
                when {
                    shown == null -> if (file.info != null) Text(name, Modifier.padding(horizontal = 20.dp), style = type.bodySmall,
                        maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    media.rasterImage && !file.workspace -> FileTile(shown, preview, 56.dp, shape)
                    else -> FileCardContent(shown, preview, when {
                        !file.workspace || file.issue != null -> if (viewable) null else shown.badge
                        file.result == null && (file.source?.sent ?: 0) > 0 -> file.progressLabel()
                        file.deferred -> stringResource(R.string.attach_deferred)
                        file.uploading -> stringResource(R.string.attach_workspace_progress)
                        else -> stringResource(R.string.attach_workspace_ready)
                    }, Modifier.padding(start = 8.dp, end = 20.dp, top = 8.dp, bottom = 8.dp))
                }
                // A workspace upload can take minutes. Its label counts, and the screen stays on for it.
                if (file.uploading && file.workspace) LinearProgressIndicator({ file.progress }, Modifier.matchParentSize()
                    .wrapContentHeight(Alignment.Bottom).height(3.dp).keepScreenOn(), color = colors.contentLink, trackColor = colors.surfaceQuaternary)
                else if (file.uploading) Box(Modifier.matchParentSize().background(colors.surfacePrimary.copy(alpha = 0.5f)),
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
            if (file.issue !is UploadIssue.TooLarge) {
                TextButton(retry, enabled = enabled) { Text(stringResource(R.string.chat_retry)) }
            }
        }
    }
}

private val DraftFile.progress: Float get() {
    val size = info?.size?.takeIf { it > 0 } ?: return 0f
    return ((source?.sent ?: 0).toFloat() / size).coerceIn(0f, 1f)
}

@Composable
private fun DraftFile.progressLabel(): String {
    if (progress > 0) return stringResource(R.string.attach_workspace_percent, (progress * 100).toInt())
    return stringResource(R.string.attach_workspace_sent, Formatter.formatShortFileSize(LocalContext.current, source?.sent ?: 0))
}

@Composable
private fun UploadIssue.label(creating: Boolean): String = when (this) {
    UploadIssue.NoWorkspace -> stringResource(if (creating) R.string.attach_select_workspace else R.string.attach_no_workspace)
    UploadIssue.Disconnected -> stringResource(R.string.attach_disconnected)
    UploadIssue.RefusedSize -> stringResource(R.string.attach_refused_size)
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
