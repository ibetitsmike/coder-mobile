package com.coder.agents.ui

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import com.coder.agents.R
import com.coder.agents.conversation.LineComment
import com.coder.agents.git.*
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun GitFileView(file: DiffFile, comment: LineComment?, pending: List<LineComment>, editable: Boolean, pane: Boolean,
    onChange: (LineComment?) -> Unit, onAdd: (LineComment) -> Unit, onBack: () -> Unit,
    previewList: @Composable () -> Unit, heading: @Composable () -> Unit, footer: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val list = rememberLazyListState()
    val horizontal = rememberScrollState()
    var expanded by rememberSaveable { mutableStateOf(false) }
    val content: @Composable ColumnScope.() -> Unit = {
        Row(Modifier.fillMaxWidth().padding(end = 16.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            IconButton(onClick = onBack) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
            if (pane) StatusBadge(file.status)
            val title = file.oldPath?.let { "$it → ${file.path}" } ?: file.path
            GitMetadataRow(Modifier.weight(1f)) {
                Text(title, style = type.code, modifier = Modifier.padding(end = 8.dp),
                    maxLines = 3, overflow = TextOverflow.Ellipsis)
                if (file.additions != 0 || file.deletions != 0) LineCounts(file.additions, file.deletions)
            }
        }
        HorizontalDivider(color = colors.borderDefault)
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            when {
                file.lines.isEmpty() -> Text(stringResource(R.string.git_no_diff), style = type.bodySmall)
                !expanded && file.large -> OutlinedButton(onClick = { expanded = true }) {
                    Text(stringResource(R.string.git_show_diff))
                }
                else -> GitDiff(file, pending, comment, editable && comment == null, list, horizontal, onChange)
            }
        }
        if (comment != null) GitComment(comment, editable, onChange, onAdd)
        else if (pane) footer()
    }
    val detail: @Composable () -> Unit = {
        BackReveal(comment?.reference, onBack, animate = comment == null, destination = if (pane) previewList else null) { frame ->
            if (pane) Column(frame) {
                if (comment == null) heading()
                content()
            } else Surface(frame, color = colors.surfacePrimary) {
                Column(Modifier.safeDrawingPadding(), content = content)
            }
        }
    }
    if (pane) detail()
    else Dialog(onDismissRequest = onBack, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        // The sheet already dims the conversation underneath the full-screen diff.
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        LaunchedEffect(window) { window?.setDimAmount(0f) }
        detail()
    }
}

@Composable
private fun GitDiff(file: DiffFile, pending: List<LineComment>, comment: LineComment?, editable: Boolean,
    list: LazyListState, horizontal: ScrollState, onSelect: (LineComment) -> Unit) {
    val markers = remember(file, pending) { file.markedLines(pending) }
    val selection = remember(file, comment?.reference) { file.markedLines(listOfNotNull(comment)) }
    var drag by remember(file) { mutableStateOf<IntRange?>(null) }
    val select by rememberUpdatedState(onSelect)
    val range = if (!editable) Modifier else Modifier.pointerInput(file) {
        fun line(y: Float) = list.layoutInfo.visibleItemsInfo.firstOrNull { y >= it.offset && y < it.offset + it.size }?.index
        var start: Int? = null
        var end: Int? = null
        detectDragGesturesAfterLongPress(onDragStart = { position ->
            start = line(position.y)?.takeIf { file.lines[it].number != null }
            end = start
            drag = start?.let { it..it }
        }, onDragCancel = { drag = null }, onDragEnd = {
            val from = start
            val to = end
            if (from != null && to != null) file.reference(from, to)?.let { select(LineComment(it)) }
            drag = null
        }) { change, _ ->
            val from = start ?: return@detectDragGesturesAfterLongPress
            val to = line(change.position.y) ?: return@detectDragGesturesAfterLongPress
            if (file.lines[to].number != null) {
                end = to
                drag = minOf(from, to)..maxOf(from, to)
            }
        }
    }
    val configuration = LocalViewConfiguration.current
    val exploration = touchExplorationEnabled()
    val height = if (exploration) 48.dp else with(LocalDensity.current) { CoderTheme.type.diff.lineHeight.toDp() }
    val targets = remember(configuration, height) {
        object : ViewConfiguration by configuration {
            override val minimumTouchTargetSize = DpSize(48.dp, height)
        }
    }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr, LocalViewConfiguration provides targets) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val width = maxWidth
            LazyColumn(Modifier.fillMaxSize().horizontalScroll(horizontal).then(range), state = list) {
                itemsIndexed(file.lines) { index, line ->
                    val click = if (editable && line.number != null) Modifier.clickable {
                        file.reference(index, index)?.let { onSelect(LineComment(it)) }
                    } else Modifier
                    GitLine(line, index in markers, index in selection || drag?.contains(index) == true,
                        Modifier.widthIn(min = width).heightIn(min = height).then(click))
                }
            }
        }
    }
}

@Composable
internal fun InlineFileDiff(file: DiffFile) {
    val height = with(LocalDensity.current) { CoderTheme.type.diff.lineHeight.toDp() }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        BoxWithConstraints(Modifier.fillMaxWidth().heightIn(max = height * 6)) {
            val width = maxWidth
            SelectionContainer {
                LazyColumn(Modifier.horizontalScroll(rememberScrollState())) {
                    itemsIndexed(file.lines) { _, line ->
                        GitLine(line, marked = false, selected = false, Modifier.widthIn(min = width).heightIn(min = height))
                    }
                }
            }
        }
    }
}

@Composable
private fun GitLine(line: DiffLine, marked: Boolean, selected: Boolean, modifier: Modifier) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.diff
    val number = line.number
    val background = when {
        selected -> colors.surfaceSelected
        line.kind == '+' -> colors.gitAddedSurface
        line.kind == '-' -> colors.gitDeletedSurface
        number == null -> colors.surfaceSecondary
        else -> colors.surfacePrimary
    }
    val sign = when (line.kind) { '-' -> "−"; '+' -> "+"; else -> " " }
    val label = number?.let { stringResource(R.string.git_line_number, it) + " $sign ${line.text}" } ?: line.text
    Row(modifier.clearAndSetSemantics { contentDescription = label }.background(background).drawBehind {
        if (marked || selected) drawRect(colors.contentLink, size = Size(3.dp.toPx(), size.height))
    }.padding(horizontal = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (number != null) {
            Text(number.toString(), style = style, modifier = Modifier.widthIn(min = 34.dp), textAlign = TextAlign.End,
                color = colors.contentSecondary, softWrap = false)
            Text(sign, style = style, modifier = Modifier.widthIn(min = 16.dp), textAlign = TextAlign.Center,
                color = if (line.kind == '-') colors.gitDeleted else colors.gitAdded)
        }
        Text(line.text, style = style, color = if (number == null) colors.contentSecondary else colors.contentPrimary,
            softWrap = false)
    }
}

@Composable
private fun GitComment(comment: LineComment, editable: Boolean, onChange: (LineComment?) -> Unit, onAdd: (LineComment) -> Unit) {
    val focus = remember { FocusRequester() }
    val type = CoderTheme.type
    fun submit() {
        if (comment.note.isBlank()) onChange(null)
        else if (editable) onAdd(comment.copy(note = comment.note.trim()))
    }
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
    Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        OutlinedTextField(value = comment.note, onValueChange = { onChange(comment.copy(note = it)) }, enabled = editable,
            label = { Text(comment.reference.title, style = type.code, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            placeholder = { Text(stringResource(R.string.git_comment_hint), style = type.bodySmall) },
            textStyle = type.bodySmall, maxLines = 4, modifier = Modifier.fillMaxWidth().focusRequester(focus).onPreviewKeyEvent {
                when {
                    it.type != KeyEventType.KeyDown -> false
                    it.key == Key.Escape -> { onChange(null); true }
                    (it.key == Key.Enter || it.key == Key.NumPadEnter) && !it.isShiftPressed -> { submit(); true }
                    else -> false
                }
            })
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            TextButton(onClick = { onChange(null) }) { Text(stringResource(android.R.string.cancel), style = type.bodySmall) }
            TextButton(onClick = ::submit, enabled = editable && comment.note.isNotBlank()) {
                Text(stringResource(R.string.git_add), style = type.button)
            }
        }
    }
    LaunchedEffect(focus) { focus.requestFocus() }
}
