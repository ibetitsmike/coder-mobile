package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.coder.agents.R
import com.coder.agents.conversation.pdf
import com.coder.agents.conversation.rasterImage
import com.coder.agents.conversation.textRanges
import com.coder.agents.conversation.video
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withContext

private const val maxZoom = 5f
private const val tapZoom = 2.5f
private const val markdownLimit = 100_000
private const val highlightLimit = 16 * 1024

internal val LocalViewerPreview = compositionLocalOf<FilePreview?> { null }

/** Shows one of `files` on the whole screen. A swipe goes to the next one. */
@Composable
internal fun AttachmentViewer(files: List<ViewerFile>, start: Int, dismiss: () -> Unit) {
    AttachmentViewer(files, start, dismiss, actions = {}, footer = {})
}

@Composable
internal fun AttachmentViewer(
    files: List<ViewerFile>,
    start: Int,
    dismiss: () -> Unit,
    actions: @Composable () -> Unit = {},
    footer: @Composable () -> Unit = {},
) {
    val pager = rememberPagerState(start) { files.size }
    val loaded = remember { mutableStateMapOf<Int, FilePreview>() }
    var zoomed by remember { mutableStateOf(false) }
    val colors = CoderTheme.colors
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = colors.surfacePrimary, contentColor = colors.contentPrimary) {
            Column(Modifier.safeDrawingPadding()) {
                val file = files[pager.currentPage]
                val result = loaded[pager.currentPage]
                val inline = file.inline
                Row(Modifier.heightIn(min = 56.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(dismiss) {
                        Icon(painterResource(R.drawable.ic_cross), stringResource(R.string.back), Modifier.size(20.dp))
                    }
                    Column(Modifier.weight(1f).padding(horizontal = 4.dp)) {
                        Text(file.displayName(), style = CoderTheme.type.barTitle, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                        if (files.size > 1) Text(stringResource(R.string.attach_position, pager.currentPage + 1, files.size),
                            style = CoderTheme.type.caption, color = colors.contentSecondary)
                    }
                    if (inline != null && result?.text != null) TextButton({
                        inline(result.text)
                        dismiss()
                    }) { Text(stringResource(R.string.attach_inline)) }
                    if (!file.expired) DownloadButton(file, result)
                    CompositionLocalProvider(LocalViewerPreview provides result) { actions() }
                }
                HorizontalPager(pager, Modifier.weight(1f).fillMaxWidth(), userScrollEnabled = !zoomed, pageSpacing = 16.dp) { page ->
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        ViewerPage(files[page], active = page == pager.settledPage, onZoomed = { zoomed = it },
                            onLoaded = { if (it == null) loaded.remove(page) else loaded[page] = it })
                    }
                }
                CompositionLocalProvider(LocalViewerPreview provides result) { footer() }
            }
        }
    }
}

@Composable
private fun ViewerPage(file: ViewerFile, active: Boolean, onZoomed: (Boolean) -> Unit, onLoaded: (FilePreview?) -> Unit) {
    var attempt by remember { mutableIntStateOf(0) }
    if (file.media.video) {
        val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
        when {
            file.expired -> ViewerNote(stringResource(R.string.attach_expired))
            active && lifecycle.isAtLeast(Lifecycle.State.RESUMED) ->
                VideoPlayer(file, R.string.attach_expired, R.string.attach_load_failed, file::openVideo)
            else -> CoderSpinner()
        }
        return
    }
    val result = if (file.expired) FilePreview(failure = AttachmentFailure(file.media.rasterImage, expired = true))
        else rememberPreview(file, thumbnail = false, attempt)
    DisposableEffect(result) {
        onLoaded(result)
        onDispose { onLoaded(null) }
    }
    val failure = result?.failure
    when {
        failure != null -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
            ViewerNote(stringResource(failure.label))
            if (failure.retryable) TextButton({ attempt++ }) { Text(stringResource(R.string.chat_retry)) }
        }
        file.media.rasterImage -> {
            val image = (result ?: file.cached)?.image
            if (image == null) CoderSpinner() else ZoomImage(image.asImageBitmap(), file.displayName(), onZoomed)
        }
        result == null -> CoderSpinner()
        file.media.pdf && result.bytes != null -> PdfView(result.bytes, onZoomed)
        result.text != null -> TextFile(file, result.text)
        else -> ViewerNote(stringResource(R.string.attach_no_preview))
    }
}

@Composable
private fun ViewerNote(text: String) =
    Text(text, Modifier.padding(24.dp), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)

// TextPreviewDialog.tsx: Markdown is formatted, the rest is code.
@Composable
private fun TextFile(file: ViewerFile, text: String) {
    val name = file.name.orEmpty().lowercase()
    val markdown = file.media == "text/markdown" || name.endsWith(".md") || name.endsWith(".markdown")
    val padding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)
    if (markdown && text.length <= markdownLimit) {
        Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(padding)) { MessageMarkdown(text) }
        return
    }
    val colors = CoderTheme.colors
    val dark = colors == CoderDarkPalette
    val engine = LocalMarkdownEngine.current
    val styled = key(file, text, dark, engine, markdown, colors) {
        val content by produceState(AnnotatedString(text)) {
            if (!file.highlighted || markdown || engine == null || text.length > highlightLimit) return@produceState
            val tokens = engine.tokens(text, null, dark, path = name) ?: return@produceState
            val highlighted = withContext(Dispatchers.Default) { shikiTokens(text, tokens, colors) } ?: return@produceState
            value = highlighted
        }
        content
    }
    val ranges = remember(text) { textRanges(text) }
    val parts = remember(text, ranges) { ranges.map { text.substring(it) } }
    val shown = remember(styled, parts, ranges) {
        if (styled.spanStyles.isEmpty()) parts.map(::AnnotatedString) else cutAnnotatedString(styled, ranges)
    }
    SelectionContainer(Modifier.fillMaxSize()) {
        LazyColumn(contentPadding = padding) {
            items(shown) { Text(it, style = CoderTheme.type.code) }
        }
    }
}

internal fun cutAnnotatedString(source: AnnotatedString, ranges: List<IntRange>): List<AnnotatedString> =
    ranges.map { source.subSequence(it.first, it.last + 1) }

// The part of a view that zoomed content covers: its size, and how far its left and top edges lie outside, in pixels.
internal data class Zoom(val scale: Float = 1f, val x: Float = 0f, val y: Float = 0f) {
    fun by(factor: Float, center: Offset, pan: Offset, view: Size): Zoom {
        val next = (scale * factor).coerceIn(1f, maxZoom)
        val grown = next / scale
        return Zoom(next, ((x + center.x) * grown - center.x - pan.x).coerceIn(0f, view.width * (next - 1)),
            ((y + center.y) * grown - center.y - pan.y).coerceIn(0f, view.height * (next - 1)))
    }

    fun toggled(center: Offset, view: Size) = by(if (scale > 1f) 1 / scale else tapZoom, center, Offset.Zero, view)
}

// Two fingers always zoom. One finger moves the content only while `pans` says so, or it is left to the pager and lists.
@Composable
private fun Modifier.zoomGestures(pans: () -> Boolean, onToggle: (Offset) -> Unit,
    onGesture: (factor: Float, center: Offset, pan: Offset) -> Unit): Modifier {
    val panning by rememberUpdatedState(pans)
    val toggle by rememberUpdatedState(onToggle)
    val gesture by rememberUpdatedState(onGesture)
    return pointerInput(Unit) { detectTapGestures(onDoubleTap = { toggle(it) }) }.pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false)
            var moved = Offset.Zero
            do {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                val fingers = event.changes.count { it.pressed && it.previousPressed }
                if (fingers > 1 || fingers == 1 && panning()) {
                    val pan = event.calculatePan()
                    moved += pan
                    if (fingers > 1 || moved.getDistance() > viewConfiguration.touchSlop) {
                        gesture(event.calculateZoom(), event.calculateCentroid(useCurrent = false), pan)
                        event.changes.forEach { if (it.positionChanged()) it.consume() }
                    }
                }
            } while (event.changes.any { it.pressed })
        }
    }
}

@Composable
private fun ZoomImage(image: ImageBitmap, description: String, onZoomed: (Boolean) -> Unit) {
    var zoom by remember { mutableStateOf(Zoom()) }
    var view by remember { mutableStateOf(IntSize.Zero) }
    ReportZoom(zoom.scale, onZoomed)
    Image(image, description, Modifier.fillMaxSize().clipToBounds().onSizeChanged {
        view = it
        zoom = Zoom()
    }.zoomGestures(pans = { zoom.scale > 1f }, onToggle = { zoom = zoom.toggled(it, view.toSize()) },
        onGesture = { factor, center, pan -> zoom = zoom.by(factor, center, pan, view.toSize()) },
    ).graphicsLayer {
        transformOrigin = TransformOrigin(0f, 0f)
        scaleX = zoom.scale
        scaleY = zoom.scale
        translationX = -zoom.x
        translationY = -zoom.y
    }, contentScale = ContentScale.Fit)
}

@Composable
private fun ReportZoom(scale: Float, onZoomed: (Boolean) -> Unit) {
    val report by rememberUpdatedState(onZoomed)
    DisposableEffect(scale > 1f) {
        report(scale > 1f)
        onDispose { report(false) }
    }
}

@Composable
private fun PdfView(bytes: ByteArray, onZoomed: (Boolean) -> Unit) {
    var pages by remember(bytes) { mutableStateOf<PdfPages?>(null) }
    var failed by remember(bytes) { mutableStateOf(false) }
    LaunchedEffect(bytes) {
        var opened: PdfPages? = null
        try {
            withContext(Dispatchers.IO) { opened = PdfPages(bytes) }
            pages = opened
            awaitCancellation()
        } catch (_: IOException) {
            failed = true
        } catch (_: SecurityException) {
            // It needs a password.
            failed = true
        } finally {
            withContext(NonCancellable + Dispatchers.IO) { opened?.close() }
        }
    }
    val document = pages
    when {
        failed -> ViewerNote(stringResource(R.string.attach_no_preview))
        document == null -> CoderSpinner()
        else -> PdfList(document, onZoomed)
    }
}

// The list itself grows, so its pages are drawn sharp and it still scrolls up and down.
@Composable
private fun PdfList(document: PdfPages, onZoomed: (Boolean) -> Unit) = BoxWithConstraints(Modifier.fillMaxSize()
    .clipToBounds().background(CoderTheme.colors.surfaceTertiary)) {
    val view = Size(constraints.maxWidth.toFloat(), constraints.maxHeight.toFloat())
    val list = rememberLazyListState()
    var zoom by remember(view) { mutableStateOf(Zoom()) }
    // Pages have about the shape of the first one until they are drawn.
    var shape by remember { mutableFloatStateOf(0.77f) }
    ReportZoom(zoom.scale, onZoomed)
    fun show(next: Zoom, center: Offset, pan: Offset) {
        val grown = next.scale / zoom.scale
        val top = (list.firstVisibleItemScrollOffset + center.y) * grown - center.y - pan.y
        if (grown != 1f) list.requestScrollToItem(list.firstVisibleItemIndex, top.roundToInt().coerceAtLeast(0))
        else list.dispatchRawDelta(-pan.y)
        zoom = next
    }
    LazyColumn(Modifier
        .draggable(rememberDraggableState { zoom = zoom.by(1f, Offset.Zero, Offset(it, 0f), view) }, Orientation.Horizontal,
            enabled = zoom.scale > 1f)
        .zoomGestures(pans = { false }, onToggle = { show(zoom.toggled(it, view), it, Offset.Zero) },
            onGesture = { factor, center, pan -> show(zoom.by(factor, center, pan, view), center, pan) })
        .layout { measurable, limits ->
            val width = (limits.maxWidth * zoom.scale).roundToInt()
            val content = measurable.measure(Constraints.fixed(width, limits.maxHeight))
            layout(limits.maxWidth, limits.maxHeight) { content.place(-zoom.x.roundToInt(), 0) }
        }, state = list, contentPadding = PaddingValues(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items(document.count) { index ->
            // Redraws in steps, and never wider than twice the screen, to save memory.
            val width = (view.width * if (zoom.scale > 1.2f) 2 else 1).roundToInt()
            val page by produceState<ImageBitmap?>(null, document, index, width) {
                value = withContext(Dispatchers.IO) { document.render(index, width) }?.asImageBitmap() ?: value
                value?.let { shape = it.width.toFloat() / it.height }
            }
            val image = page
            val frame = Modifier.fillMaxWidth().aspectRatio(if (image == null) shape else image.width.toFloat() / image.height)
            if (image == null) Box(frame.background(Color.White)) else {
                Image(image, stringResource(R.string.attach_position, index + 1, document.count), frame)
            }
        }
    }
}
