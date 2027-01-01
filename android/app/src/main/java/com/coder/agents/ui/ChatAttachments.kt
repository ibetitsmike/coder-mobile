package com.coder.agents.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.text.format.Formatter
import android.util.LruCache
import android.widget.Toast
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.attachmentShareDirectory
import com.coder.agents.auth.HttpFailure
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.validResourceId
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

private sealed interface Selection {
    class Files(val files: List<ViewerFile>, val start: Int) : Selection
    class Recording(val id: String) : Selection
}

private fun selection(files: List<ViewerFile>, file: ViewerFile): Selection.Files {
    val shown = files.filter { it === file || it.media.viewable && !it.expired }
    return Selection.Files(shown, shown.indexOf(file))
}

internal data class AttachmentFailure(val image: Boolean, val expired: Boolean, val message: Int? = null) {
    val label: Int get() = message ?: when {
        expired && image -> R.string.attach_expired_image
        expired -> R.string.attach_expired
        image -> R.string.attach_image_failed
        else -> R.string.attach_load_failed
    }
    val retryable: Boolean get() = !expired && message == null

    companion object {
        fun fromStatus(image: Boolean, status: Int) = AttachmentFailure(image, expired = status == 404)
    }
}

private class Viewer(
    private val source: ChatFiles,
    val selection: MutableState<Selection?>,
    private val evicted: State<Set<String>>,
    private val missing: MutableSet<String>,
) {
    private val thumbnails = object : LruCache<Pair<String, String>, FilePreview>(16 * 1024 * 1024) {
        override fun sizeOf(key: Pair<String, String>, value: FilePreview) =
            1 + (value.image?.allocationByteCount ?: 0) + 2 * (value.text?.length ?: 0)
    }
    private val thumbnailSlot = Semaphore(1)
    private val fullSlot = Semaphore(1)

    fun expired(id: String?) = id != null && (id in evicted.value || id in missing)

    fun stored(file: ChatAttachment, inline: ((String) -> Unit)? = null, messageId: Long? = null): ViewerFile =
        Stored(file, inline, messageId)

    fun open(files: List<ViewerFile>, file: ViewerFile) {
        selection.value = selection(files, file)
    }

    private inner class Stored(private val file: ChatAttachment, override val inline: ((String) -> Unit)?,
        override val messageId: Long?) : ViewerFile {
        private val key = file.cacheKey?.let { it to file.media }
        override val name get() = file.name
        override val media get() = file.media
        override val badge get() = file.badge
        override val downloadName get() = file.downloadName
        override val expired get() = expired(file.id)
        override val cached get() = key?.let(thumbnails::get)

        override suspend fun preview() = when {
            !media.viewable || media.video -> FilePreview()
            else -> load(thumbnail = true)
        }

        override suspend fun load() = load(thumbnail = false)

        private suspend fun load(thumbnail: Boolean): FilePreview {
            fun immediate() = if (expired) failed(expired = true) else cached.takeIf { thumbnail }
            // A sibling may have filled the cache or confirmed a 404 while we waited.
            return immediate() ?: (if (thumbnail) thumbnailSlot else fullSlot).withPermit { immediate() ?: read(thumbnail) }
        }

        private fun failed(expired: Boolean) = FilePreview(failure = AttachmentFailure(media.rasterImage, expired))

        private suspend fun read(thumbnail: Boolean): FilePreview = try {
            withContext(Dispatchers.IO) {
                decodePreview(FileInfo(downloadName, media), source.download(file), thumbnail)
                    .also { if (thumbnail && key != null) thumbnails.put(key, it) }
            }
        } catch (e: HttpFailure) {
            val failure = AttachmentFailure.fromStatus(media.rasterImage, e.status)
            if (failure.expired && file.id != null) missing.add(file.id)
            FilePreview(failure = failure)
        } catch (_: IOException) {
            failed(expired = false)
        } catch (_: IllegalArgumentException) {
            failed(expired = false)
        }

        override suspend fun openVideo(cache: File) = privateFile(cache) { sink ->
            if (file.id != null) source.recording(file.id, sink) else sink.write(source.download(file))
        }
    }
}

internal val LocalEvictedFiles = compositionLocalOf { emptySet<String>() }
private val LocalViewer = staticCompositionLocalOf<Viewer?> { null }

// Opens one of `files`. New chat has no chat to keep the selection, so it stays here.
@Composable
internal fun rememberFileOpener(): (List<ViewerFile>, ViewerFile) -> Unit {
    val viewer = LocalViewer.current
    if (viewer != null) return viewer::open
    var selection by remember { mutableStateOf<Selection.Files?>(null) }
    selection?.let { AttachmentViewer(it.files, it.start, dismiss = { selection = null }) }
    return { files, file -> selection = selection(files, file) }
}

@Composable
internal fun rememberStoredFiles(files: List<ChatAttachment>, messages: List<Long?> = emptyList()): List<ViewerFile> {
    val viewer = LocalViewer.current
    return remember(viewer, files, messages) {
        if (viewer == null) emptyList() else files.mapIndexed { index, file -> viewer.stored(file, messageId = messages.getOrNull(index)) }
    }
}

@Composable
internal fun ChatAttachments(source: ChatFiles, evicted: Set<String>, onShowInChat: (Long) -> Unit = {}, content: @Composable () -> Unit) {
    val selected = retain(source) { mutableStateOf<Selection?>(null) }
    val missing = retain(source) { mutableStateSetOf<String>() }
    val known = rememberUpdatedState(evicted)
    val viewer = remember(source) { Viewer(source, selected, known, missing) }
    val unavailable = remember(evicted, missing.toSet()) { if (missing.isEmpty()) evicted else evicted + missing }
    CompositionLocalProvider(LocalViewer provides viewer, LocalEvictedFiles provides unavailable) {
        content()
        selected.value?.let { selection ->
            val dismiss = { selected.value = null }
            key(selection) {
                when (selection) {
                    is Selection.Files -> AttachmentViewer(selection.files, selection.start, dismiss, onShowInChat = onShowInChat)
                    is Selection.Recording -> RecordingPlayback(source, selection.id, dismiss)
                }
            }
        }
    }
}

@Composable
internal fun ViewerFile.displayName() = name ?: stringResource(when {
    media.rasterImage -> R.string.attach_image
    media.previewText -> R.string.attach_text
    else -> R.string.attach_other
})

@Composable
internal fun rememberPreview(file: ViewerFile, thumbnail: Boolean, attempt: Int = 0): FilePreview? {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var result by remember(file, attempt) { mutableStateOf(if (thumbnail) file.cached else null) }
    LaunchedEffect(file, attempt, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            if (result == null) result = if (thumbnail) file.preview() else file.load()
        }
    }
    return result
}

private class FileAction(val busy: Boolean, val start: () -> Unit)

@Composable
private fun rememberFileAction(file: ViewerFile, loaded: FilePreview?, failed: String, use: suspend (ByteArray) -> Unit): FileAction {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember(file) { mutableStateOf(false) }
    return FileAction(busy) {
        if (!busy) {
            busy = true
            scope.launch {
                try {
                    use((loaded?.bytes ?: file.load().bytes) ?: throw IOException())
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    Toast.makeText(context, failed, Toast.LENGTH_LONG).show()
                } finally {
                    busy = false
                }
            }
        }
    }
}

// Null for a file that is already on the device.
@Composable
private fun rememberDownload(file: ViewerFile, loaded: FilePreview? = null): FileAction? {
    val name = file.downloadName ?: return null
    val save = LocalAttachmentDownload.current ?: return null
    return rememberFileAction(file, loaded, stringResource(R.string.attach_download_failed, name)) { save(name, it) }
}

/** Share, and a menu with Copy and the way to the file's message. Empty for a file that is already on the device. */
@Composable
internal fun AttachmentActions(file: ViewerFile, loaded: FilePreview?, onShowInChat: ((Long) -> Unit)?) {
    val name = file.downloadName ?: return
    val context = LocalContext.current
    val root = attachmentShareDirectory(context, LocalImageOrigin.current)
    val title = stringResource(R.string.attach_share)
    val copyLabel = stringResource(R.string.attach_copy)
    val share = rememberFileAction(file, loaded, stringResource(R.string.attach_share_failed, name)) {
        context.shareFile(File(root, "share"), name, if (file.media.viewable) file.media else unknownMedia, it, title)
    }
    // Apart from the shared file, so that the next share does not empty the clipboard.
    val copy = rememberFileAction(file, loaded, stringResource(R.string.attach_copy_failed, name)) {
        if (file.media.rasterImage) {
            val item = ClipData.Item(context.shareableFile(File(root, "copy"), name, it))
            context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData(name, arrayOf(file.media), item))
        } else context.copyOrTell(copyLabel, it.decodeToString())
    }
    val message = file.messageId.takeIf { onShowInChat != null }
    val copies = !file.expired && (file.media.rasterImage || file.media.previewText)
    val tint = CoderTheme.colors.contentSecondary
    if (!file.expired) IconButton(share.start, enabled = !share.busy) {
        if (share.busy) CoderSpinner(16.dp)
        else Icon(painterResource(R.drawable.ic_action_share), title, Modifier.size(20.dp), tint = tint)
    }
    if (copies || message != null) Box {
        var open by remember { mutableStateOf(false) }
        IconButton({ open = true }, enabled = !copy.busy) {
            if (copy.busy) CoderSpinner(16.dp)
            else Icon(painterResource(R.drawable.ic_more), stringResource(R.string.action_more), Modifier.size(20.dp), tint = tint)
        }
        DropdownMenu(open, { open = false }) {
            if (copies) DropdownMenuItem({ Text(copyLabel) }, {
                open = false
                copy.start()
            })
            if (message != null) DropdownMenuItem({ Text(stringResource(R.string.attach_show_in_chat)) }, {
                open = false
                onShowInChat?.invoke(message)
            })
        }
    }
}

@Composable
internal fun DownloadButton(file: ViewerFile, loaded: FilePreview? = null) {
    val download = rememberDownload(file, loaded) ?: return
    IconButton(download.start, enabled = !download.busy) {
        if (download.busy) CoderSpinner(16.dp) else Icon(painterResource(R.drawable.ic_download),
            stringResource(R.string.attach_download_name, file.displayName()), Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
    }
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
                rememberPreview(remember(viewer, thumbnail) { viewer.stored(ChatAttachment(null, "image/jpeg", thumbnail)) }, thumbnail = true)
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

// A square with the file's picture, or its type. `preview` is null while it loads.
@Composable
internal fun FileTile(file: ViewerFile, preview: FilePreview?, size: Dp, shape: Shape = RoundedCornerShape(6.dp)) {
    val colors = CoderTheme.colors
    Box(Modifier.size(size).clip(shape).background(colors.surfaceSecondary), contentAlignment = Alignment.Center) {
        val tint = colors.contentSecondary
        val icon = Modifier.size(minOf(size * 0.6f, 20.dp))
        when {
            file.expired || preview?.failure != null -> Icon(painterResource(R.drawable.ic_warning), null, icon, tint = colors.contentWarning)
            preview?.image != null -> {
                Image(preview.image.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
                    alignment = if (file.media.pdf) Alignment.TopCenter else Alignment.Center)
                if (file.media.video) Box(Modifier.size(size * 0.6f).background(colors.surfacePrimary.copy(alpha = 0.7f), CircleShape),
                    contentAlignment = Alignment.Center) {
                    Icon(painterResource(R.drawable.ic_start), null, Modifier.size(size * 0.35f), tint = colors.contentPrimary)
                }
            }
            preview == null && file.media.viewable -> CoderSpinner(minOf(size * 0.6f, 16.dp))
            file.media.video -> Icon(painterResource(R.drawable.ic_start), null, icon, tint = tint)
            file.media.previewText -> Icon(painterResource(R.drawable.ic_receipt_file_text), null, icon, tint = tint)
            file.badge.isNotEmpty() && size >= 32.dp -> Text(file.badge, style = CoderTheme.type.label.copy(fontSize = 10.sp), color = tint, maxLines = 1)
            else -> Icon(painterResource(R.drawable.ic_file), null, icon, tint = tint)
        }
    }
}

// The name of a file with a small preview (MessageAttachmentCard.tsx).
@Composable
internal fun FileCardContent(file: ViewerFile, preview: FilePreview?, status: String?, modifier: Modifier = Modifier) {
    val colors = CoderTheme.colors
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        FileTile(file, preview, 40.dp)
        Column(Modifier.weight(1f, fill = false)) {
            Text(file.displayName(), style = CoderTheme.type.bodySmall, color = colors.contentPrimary, maxLines = 1,
                overflow = TextOverflow.MiddleEllipsis)
            val snippet = preview?.text?.takeIf { status == null && it.isNotEmpty() }
            if (snippet != null) Text(snippet, style = CoderTheme.type.mono.copy(fontSize = 11.sp), color = colors.contentSecondary,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            else Text(status ?: stringResource(if (file.media.viewable) R.string.attach_view_file else R.string.attach_download),
                style = CoderTheme.type.caption, color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// `files` are the ones a swipe in the viewer reaches.
@Composable
private fun FileCard(file: ViewerFile, files: List<ViewerFile>, fill: Boolean = false, downloads: Boolean = true) {
    val viewer = LocalViewer.current ?: return
    val colors = CoderTheme.colors
    var attempt by remember(file) { mutableIntStateOf(0) }
    val preview = if (file.expired) null else rememberPreview(file, thumbnail = true, attempt)
    val failure = if (file.expired) AttachmentFailure(file.media.rasterImage, expired = true) else preview?.failure
    val download = rememberDownload(file)
    val viewable = file.media.viewable
    val name = file.displayName()
    val action = when {
        failure != null -> stringResource(failure.label) + ", " + name
        !viewable -> stringResource(R.string.attach_download_name, name)
        file.name == null && file.media.previewText -> stringResource(R.string.attach_view_text)
        else -> stringResource(R.string.attach_view, name)
    }
    Surface(onClick = {
        when {
            failure?.retryable == true -> attempt++
            viewable -> viewer.open(files, file)
            else -> download?.start()
        }
    }, modifier = if (fill) Modifier.fillMaxWidth() else Modifier.widthIn(max = 320.dp), enabled = !file.expired && (viewable || download?.busy == false), shape = RoundedCornerShape(8.dp),
        color = colors.surfaceTertiary, contentColor = colors.contentPrimary, border = BorderStroke(1.dp, colors.borderDefault)) {
        Row(Modifier.heightIn(min = 64.dp).padding(start = 12.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            FileCardContent(file, preview, failure?.let { stringResource(it.label) },
                Modifier.weight(1f, fill).padding(vertical = 8.dp).clearAndSetSemantics { contentDescription = action })
            if (!file.expired && (downloads || !viewable)) DownloadButton(file) else Spacer(Modifier.width(8.dp))
        }
    }
}

// A picture alone keeps its shape. One of several is a square. A tool's picture, which has a label, shows whole.
@Composable
private fun ImageAttachment(file: ViewerFile, files: List<ViewerFile>, alone: Boolean, label: String? = null) {
    val viewer = LocalViewer.current ?: return
    val colors = CoderTheme.colors
    var attempt by remember(file) { mutableIntStateOf(0) }
    val preview = if (file.expired) null else rememberPreview(file, thumbnail = true, attempt)
    val failure = if (file.expired) AttachmentFailure(image = true, expired = true) else preview?.failure
    val image = preview?.image
    val action = label ?: stringResource(R.string.attach_view, file.displayName())
    val retries = failure?.retryable == true
    Surface(onClick = { if (retries) attempt++ else viewer.open(files, file) }, enabled = failure == null || retries,
        shape = RoundedCornerShape(8.dp), color = colors.surfaceTertiary, contentColor = colors.contentSecondary,
        border = BorderStroke(1.dp, colors.borderDefault), modifier = Modifier.semantics { if (failure == null) contentDescription = action }) {
        when {
            // ToolResultImage.tsx: its own size, at most max-h-96.
            image != null && label != null -> Image(image.asImageBitmap(), null,
                Modifier.sizeIn(maxWidth = image.width.dp, maxHeight = minOf(image.height, 384).dp)
                    .aspectRatio(image.width.toFloat() / image.height))
            image != null && alone -> Image(image.asImageBitmap(), null, Modifier.sizeIn(maxWidth = 240.dp, maxHeight = 200.dp)
                .aspectRatio((image.width.toFloat() / image.height).coerceIn(0.4f, 3f)), contentScale = ContentScale.Crop)
            image != null -> Image(image.asImageBitmap(), null, Modifier.size(112.dp), contentScale = ContentScale.Crop)
            else -> Column(if (alone) Modifier.size(160.dp, 120.dp) else Modifier.size(112.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
                if (failure == null) CoderSpinner(16.dp) else {
                    Icon(painterResource(R.drawable.ic_warning), null, Modifier.size(18.dp), tint = colors.contentWarning)
                    Text(stringResource(failure.label), style = CoderTheme.type.caption, textAlign = TextAlign.Center)
                    if (retries) Text(stringResource(R.string.chat_retry), style = CoderTheme.type.label, color = colors.contentLink)
                }
            }
        }
    }
}

@Composable
internal fun ToolMediaContent(media: ToolMedia, label: String) {
    val files = rememberStoredFiles(remember(media.file) { listOfNotNull(media.file) })
    val inset = Modifier.padding(horizontal = 12.dp, vertical = 10.dp)
    if (media.file == null) Text(stringResource(R.string.tool_media_unavailable, media.type), inset,
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    else files.forEach { Box(inset) { ImageAttachment(it, files, alone = true, label) } }
    if (media.text.isNotBlank()) ToolDetail(AnnotatedString(media.text))
}

// A file in the live answer, before the answer's files move into the turn's pill.
@Composable
internal fun AnswerAttachment(attachment: ChatAttachment, siblings: List<ChatAttachment>) {
    val files = rememberStoredFiles(siblings)
    val file = files.getOrNull(siblings.indexOf(attachment)) ?: return
    if (file.media.rasterImage) ImageAttachment(file, files, alone = true) else FileCard(file, files)
}

@Composable
internal fun UserAttachments(blocks: List<MessageBlock>) {
    val references = remember(blocks) { blocks.filterIsInstance<MessageBlock.Reference>() }
    val uploads = references.mapNotNull { it.upload }
    val files = rememberStoredFiles(remember(references) {
        references.mapNotNull { it.attachment }.sortedByDescending { it.media.rasterImage }
    })
    if (files.isEmpty() && uploads.isEmpty()) return
    val images = files.filter { it.media.rasterImage }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (images.size == 1) ImageAttachment(images.single(), files, alone = true)
        else if (images.isNotEmpty()) LazyRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            items(images) { ImageAttachment(it, files, alone = false) }
        }
        for (file in files.drop(images.size)) key(file) { FileCard(file, files, downloads = false) }
        uploads.forEach { WorkspaceUploadChip(it) }
    }
}

// Its bytes are in the workspace, so there is nothing to show or download (WorkspaceFileChip.tsx).
@Composable
private fun WorkspaceUploadChip(upload: WorkspaceUpload) {
    val colors = CoderTheme.colors
    Surface(shape = RoundedCornerShape(8.dp), color = colors.surfaceTertiary, contentColor = colors.contentPrimary,
        border = BorderStroke(1.dp, colors.borderDefault), modifier = Modifier.widthIn(max = 320.dp)) {
        Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_hard_drive), stringResource(R.string.attach_workspace_ready), Modifier.size(16.dp), tint = colors.contentSecondary)
            Column(Modifier.weight(1f, fill = false)) {
                Text(upload.name, style = CoderTheme.type.bodySmall, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                Text(upload.path, style = CoderTheme.type.mono, color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.StartEllipsis)
            }
            if (upload.size > 0) Text(Formatter.formatShortFileSize(LocalContext.current, upload.size), style = CoderTheme.type.caption,
                color = colors.contentSecondary)
        }
    }
}

private const val stackSize = 3

/** The small buttons under an answer (TurnAttachments.tsx, WebSearchSources.tsx). */
@Composable
internal fun TurnPill(onClick: () -> Unit, label: String, modifier: Modifier = Modifier, leadingIcon: (@Composable () -> Unit)? = null) {
    val colors = CoderTheme.colors
    Surface(onClick, modifier.semantics { role = Role.Button }, shape = CircleShape, color = colors.surfaceSecondary,
        contentColor = colors.contentSecondary) {
        Row(Modifier.heightIn(min = 32.dp).padding(start = if (leadingIcon == null) 12.dp else 6.dp, end = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            leadingIcon?.invoke()
            Text(label, style = CoderTheme.type.caption)
        }
    }
}

@Composable
internal fun TurnAttachments(attachments: List<ChatAttachment>) {
    var expanded by remember { mutableStateOf(false) }
    val files = rememberStoredFiles(attachments)
    val colors = CoderTheme.colors
    val count = stringResource(R.string.attach_count, attachments.size)
    TurnPill({ expanded = true }, stringResource(R.string.attach_title), Modifier.semantics { contentDescription = count },
        leadingIcon = {
            Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
                // Parts two overlapping files, and is the pill itself around one.
                val ring = Modifier.border(1.dp, colors.surfaceSecondary, CircleShape)
                for (file in files.take(stackSize)) key(file) {
                    Box(ring) { FileTile(file, if (file.media.rasterImage) rememberPreview(file, thumbnail = true) else FilePreview(), 20.dp, CircleShape) }
                }
                if (files.size > stackSize) Box(ring.heightIn(min = 20.dp).widthIn(min = 20.dp).background(colors.surfaceSecondary, CircleShape)
                    .padding(horizontal = 4.dp), contentAlignment = Alignment.Center) {
                    Text("+${files.size - stackSize}", style = CoderTheme.type.caption.copy(fontSize = 10.sp))
                }
            }
        })
    if (expanded) AgentSheet({ expanded = false }) {
        Text(stringResource(R.string.attach_title), Modifier.padding(horizontal = 16.dp), style = CoderTheme.type.barTitle)
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(files) { FileCard(it, files, fill = true) }
            if (files.any { it.expired }) item {
                Text(stringResource(R.string.attach_expiration_reason), style = CoderTheme.type.caption, color = colors.contentSecondary)
            }
        }
    }
}

// Null outside a chat.
@Composable
internal fun rememberStoredFile(): ((ChatAttachment, (String) -> Unit) -> ViewerFile)? {
    val viewer = LocalViewer.current ?: return null
    return remember(viewer) { { file, inline -> viewer.stored(file, inline) } }
}
