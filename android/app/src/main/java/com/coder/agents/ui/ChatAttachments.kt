package com.coder.agents.ui

import android.graphics.Bitmap
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

private sealed interface Selection {
    class File(val file: ChatAttachment, val draft: DraftFile?) : Selection
    class Recording(val id: String) : Selection
}

internal data class AttachmentFailure(val image: Boolean, val expired: Boolean) {
    val label: Int get() = when {
        expired && image -> R.string.attach_expired_image
        expired -> R.string.attach_expired
        image -> R.string.attach_image_failed
        else -> R.string.attach_load_failed
    }
    val retryable: Boolean get() = !expired

    companion object {
        fun fromStatus(image: Boolean, status: Int) = AttachmentFailure(image, expired = status == 404)
    }
}

private class Preview(val bytes: ByteArray? = null, val image: Bitmap? = null, val text: String? = null,
    val failure: AttachmentFailure? = null)

private class Viewer(
    val feed: ConversationFeed,
    val selection: MutableState<Selection?>,
    private val missing: MutableSet<String>,
    val expired: () -> Unit,
) {
    private val thumbnails = object : LruCache<Pair<String, String>, Bitmap>(4 * 1024 * 1024) {
        override fun sizeOf(key: Pair<String, String>, value: Bitmap) = value.allocationByteCount
    }
    private val thumbnailSlot = Semaphore(1)
    private val fullSlot = Semaphore(1)

    suspend fun load(file: ChatAttachment, thumbnail: Boolean): Preview {
        val cacheKey = if (thumbnail && file.id != null) file.id to file.media else null
        fun immediate(): Preview? {
            if (file.id in missing) return Preview(failure = AttachmentFailure(file.media.rasterImage, expired = true))
            return cacheKey?.let(thumbnails::get)?.let { Preview(image = it) }
        }
        immediate()?.let { return it }
        val slot = if (thumbnail) thumbnailSlot else fullSlot
        // A sibling may have filled the cache or confirmed a 404 while we waited.
        return slot.withPermit { immediate() ?: read(file, thumbnail, cacheKey) }
    }

    private suspend fun read(file: ChatAttachment, thumbnail: Boolean, cacheKey: Pair<String, String>?): Preview {
        val image = file.media.rasterImage
        fun failed() = Preview(failure = AttachmentFailure(image, expired = false))
        return try {
            withContext(Dispatchers.IO) {
                val bytes = feed.download(file)
                val bitmap = if (!image) null else MemoryAttachment(FileInfo(file.downloadName, file.media), bytes)
                    .bitmap(if (thumbnail) 384 else 2048, file.media)
                if (cacheKey != null && bitmap != null) thumbnails.put(cacheKey, bitmap)
                Preview(if (thumbnail) null else bytes, bitmap, if (file.media.previewText) bytes.decodeToString() else null)
            }
        } catch (_: SessionExpired) {
            expired()
            failed()
        } catch (e: HttpFailure) {
            val failure = AttachmentFailure.fromStatus(image, e.status)
            if (failure.expired && file.id != null) missing.add(file.id)
            Preview(failure = failure)
        } catch (_: IOException) {
            failed()
        } catch (_: IllegalArgumentException) {
            failed()
        }
    }
}

internal val LocalEvictedFiles = compositionLocalOf { emptySet<String>() }
private val LocalViewer = staticCompositionLocalOf<Viewer?> { null }

// Opens an attachment in the conversation's preview from outside the chat
// body, null when no viewer is composed (PanelFeature ChatOverviewCard
// attachments). The caller closes its own overlay first.
@Composable
internal fun rememberAttachmentOpener(): ((ChatAttachment) -> Unit)? {
    val viewer = LocalViewer.current ?: return null
    return remember(viewer) { { file: ChatAttachment -> viewer.selection.value = Selection.File(file, null) } }
}

@Composable
internal fun ChatAttachments(feed: ConversationFeed, evicted: Set<String>, onExpired: () -> Unit, content: @Composable () -> Unit) {
    val selected = retain(feed) { mutableStateOf<Selection?>(null) }
    val expired by rememberUpdatedState(onExpired)
    val missing = retain(feed) { mutableStateSetOf<String>() }
    val viewer = remember(feed) { Viewer(feed, selected, missing) { expired() } }
    val unavailable = remember(evicted, missing.toSet()) { if (missing.isEmpty()) evicted else evicted + missing }
    CompositionLocalProvider(LocalViewer provides viewer, LocalEvictedFiles provides unavailable) {
        content()
        selected.value?.let { selection ->
            val dismiss = { selected.value = null }
            key(selection) {
                when (selection) {
                    is Selection.File -> PreviewDialog(selection, dismiss)
                    is Selection.Recording -> RecordingPlayback(feed, selection.id, onExpired, dismiss)
                }
            }
        }
    }
}

@Composable
internal fun ChatAttachment.displayName() = name ?: stringResource(when {
    media.rasterImage -> R.string.attach_image
    media.previewText -> R.string.attach_text
    else -> R.string.attach_other
})

@Composable
private fun preview(file: ChatAttachment, thumbnail: Boolean, attempt: Int = 0): Preview? {
    val viewer = LocalViewer.current ?: return null
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var result by remember(viewer, file, attempt) { mutableStateOf<Preview?>(null) }
    LaunchedEffect(viewer, file, attempt, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            if (result == null) result = viewer.load(file, thumbnail)
        }
    }
    return result
}

@Composable
internal fun RecordingPreview(id: String, thumbnail: String?) {
    val viewer = LocalViewer.current ?: return
    val evicted = LocalEvictedFiles.current
    val colors = CoderTheme.colors
    val frame = Modifier.heightIn(min = 128.dp).widthIn(max = 228.dp)
    val expired = id in evicted
    val available = validResourceId(id)
    if (expired || !available) {
        val label = if (expired) R.string.recording_expired else R.string.recording_unavailable
        Text(stringResource(label), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
        return
    }
    Surface(onClick = { viewer.selection.value = Selection.Recording(id) }, modifier = frame, shape = MaterialTheme.shapes.small,
        color = colors.surfaceTertiary, contentColor = colors.contentPrimary) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            val image = if (thumbnail == null || thumbnail in evicted) null else {
                preview(ChatAttachment(null, "image/jpeg", thumbnail), thumbnail = true)
            }
            if (image?.image != null) Image(image.image.asImageBitmap(), stringResource(R.string.recording_thumbnail),
                Modifier.matchParentSize(), contentScale = ContentScale.Crop)
            Column(Modifier.padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Surface(shape = MaterialTheme.shapes.large, color = colors.surfacePrimary, contentColor = colors.contentPrimary) {
                    Icon(painterResource(R.drawable.ic_start), stringResource(R.string.recording_view), Modifier.padding(10.dp))
                }
                if (image?.failure != null || thumbnail in evicted) {
                    Text(stringResource(R.string.recording_thumbnail_failed), style = CoderTheme.type.caption)
                }
            }
        }
    }
}

@Composable
internal fun ChatFileCard(file: ChatAttachment, draft: DraftFile? = null, enabled: Boolean = true, onOpen: () -> Unit = {}) {
    val viewer = LocalViewer.current
    val name = file.displayName()
    val image = file.media.rasterImage
    if (draft == null && file.id in LocalEvictedFiles.current) {
        val failure = AttachmentFailure(image, expired = true)
        Column(Modifier.widthIn(max = 240.dp).padding(10.dp)) {
            Text(name, style = CoderTheme.type.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(stringResource(failure.label), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        return
    }
    val action = if (file.name == null && file.media.previewText) stringResource(R.string.attach_view_text)
        else stringResource(R.string.attach_view, name)
    val colors = CoderTheme.colors
    Surface(onClick = {
        viewer?.selection?.value = Selection.File(file, draft)
        onOpen()
    }, enabled = viewer != null && enabled, color = colors.surfaceTertiary, shape = MaterialTheme.shapes.small,
        modifier = Modifier.widthIn(max = 240.dp).semantics { contentDescription = action }) {
        val thumbnail = draft != null && image
        Column(Modifier.padding(if (thumbnail) 0.dp else 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (image) {
                val result = preview(file, thumbnail = true)
                when {
                    result == null -> Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
                    result.image != null -> Image(result.image.asImageBitmap(), null,
                        if (thumbnail) Modifier.size(56.dp) else Modifier.sizeIn(maxWidth = 192.dp, maxHeight = 144.dp),
                        contentScale = if (thumbnail) ContentScale.Crop else ContentScale.Fit)
                    result.failure != null -> Text(stringResource(result.failure.label), style = CoderTheme.type.caption, color = colors.contentDestructive)
                }
            } else if (file.badge.isNotEmpty()) Text(file.badge, style = CoderTheme.type.caption, color = colors.contentSecondary)
            if (!thumbnail) Text(name, style = CoderTheme.type.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (!image && !file.media.previewText) Text(stringResource(R.string.attach_download), style = CoderTheme.type.caption)
        }
    }
}

@Composable
internal fun UserAttachments(blocks: List<MessageBlock>) {
    val files = remember(blocks) { blocks.mapNotNull { (it as? MessageBlock.Reference)?.attachment } }
    if (files.isNotEmpty()) LazyRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
        items(files) { ChatFileCard(it) }
    }
}

@Composable
internal fun TurnAttachments(files: List<ChatAttachment>) {
    var expanded by remember { mutableStateOf(false) }
    val title = stringResource(R.string.attach_count, files.size)
    AssistChip(onClick = { expanded = true }, label = { Text(title, style = CoderTheme.type.caption) })
    if (expanded) AlertDialog(onDismissRequest = { expanded = false }, title = { Text(title, style = CoderTheme.type.heading) },
        text = {
            val evicted = LocalEvictedFiles.current
            LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(files) { file -> ChatFileCard(file) { expanded = false } }
                if (files.any { it.id in evicted }) item {
                    Text(stringResource(R.string.attach_expiration_reason), style = CoderTheme.type.caption,
                        color = CoderTheme.colors.contentSecondary)
                }
            }
        }, confirmButton = { TextButton({ expanded = false }) { Text(stringResource(R.string.back)) } })
}

@Composable
private fun PreviewDialog(selection: Selection.File, dismiss: () -> Unit) {
    val viewer = LocalViewer.current ?: return
    val save = LocalAttachmentDownload.current
    val file = selection.file
    var attempt by remember { mutableIntStateOf(0) }
    val result = if (selection.draft == null && file.id in LocalEvictedFiles.current) {
        Preview(failure = AttachmentFailure(file.media.rasterImage, expired = true))
    } else preview(file, thumbnail = false, attempt)
    AlertDialog(onDismissRequest = dismiss, title = {
        Text(file.displayName(), style = CoderTheme.type.heading, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }, text = {
        when {
            result == null -> CoderSpinner()
            result.failure != null -> Text(stringResource(result.failure.label))
            result.image != null -> Image(result.image.asImageBitmap(), file.displayName(), Modifier.fillMaxWidth())
            result.text != null -> AttachmentText(result.text)
            else -> Text(file.media, style = CoderTheme.type.code, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }, confirmButton = {
        if (result?.bytes != null) {
            val draft = selection.draft
            if (draft != null && result.text != null) TextButton({
                viewer.feed.edit { current ->
                    if (current.files.none { it === draft }) current
                    else current.replace(draft, null).copy(text = current.text + result.text)
                }
                dismiss()
            }) { Text(stringResource(R.string.attach_inline)) }
            TextButton({ save?.invoke(file.downloadName, result.bytes) }, enabled = save != null) {
                Text(stringResource(R.string.attach_download))
            }
        } else if (result?.failure?.retryable == true) {
            TextButton({ attempt++ }) { Text(stringResource(R.string.chat_retry)) }
        }
    }, dismissButton = { TextButton(dismiss) { Text(stringResource(R.string.back)) } })
}
