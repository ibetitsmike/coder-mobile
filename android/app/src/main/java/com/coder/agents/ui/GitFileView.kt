package com.coder.agents.ui

import android.content.Context
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import com.coder.agents.R
import com.coder.agents.conversation.LineComment
import com.coder.agents.git.*
import com.coder.agents.files.fileNameText
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.countInvisibleCharacters
import com.coder.agents.wire.shownText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** The path in three lines. When it is longer, folders at the start give way so that the file name stays. */
@Composable
private fun DiffTitle(oldPath: String?, path: String, modifier: Modifier) = BoxWithConstraints(modifier) {
    val style = CoderTheme.type.code
    val measurer = rememberTextMeasurer()
    val titles = remember(oldPath, path) { diffTitles(oldPath, path) }
    val title = remember(titles, constraints.maxWidth, style, LocalDensity.current) {
        titles.firstOrNull { !measurer.measure(it, style, maxLines = 3, constraints = Constraints(maxWidth = constraints.maxWidth)).hasVisualOverflow }
            ?: titles.last()
    }
    // Only a file name that is longer than three lines itself gets more.
    Text(title, if (title == titles.first()) Modifier else Modifier.semantics { contentDescription = titles.first() },
        style = style, maxLines = if (title == titles.last()) 6 else 3, overflow = TextOverflow.Ellipsis)
}

/** From the whole title to the bare file name, each with one folder less. */
internal fun diffTitles(oldPath: String?, path: String): List<String> {
    fun short(text: String, folders: Int): String {
        val parts = text.split('/')
        val dropped = folders.coerceAtMost(parts.size - 1)
        return if (dropped == 0) text else "…/" + parts.drop(dropped).joinToString("/")
    }
    val depth = maxOf(path.count { it == '/' }, oldPath?.count { it == '/' } ?: 0)
    val titles = (0..depth).map { n -> if (oldPath == null) short(path, n) else "${short(oldPath, n)} → ${short(path, n)}" }
    return (titles + path.substringAfterLast('/')).distinct()
}

@Composable
internal fun GitFileView(current: DiffFile, comment: LineComment?, pending: List<LineComment>, style: DiffStyle, editable: Boolean, pane: Boolean,
    readFile: (suspend (String) -> WorkspaceText)?, onChange: (LineComment?) -> Unit, onAdd: (LineComment) -> Unit, onBack: () -> Unit,
    onNext: (() -> Unit)?, onReview: () -> Unit, previewList: @Composable () -> Unit, heading: @Composable () -> Unit, footer: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    // Each file starts anew, while the dialog around it stays open.
    val path = current.path
    val list = key(path) { rememberLazyListState() }
    val horizontal = key(path) { rememberScrollState() }
    var expanded by key(path) { rememberSaveable { mutableStateOf(false) } }
    // New changes could remove the line that an open comment is about.
    var held by key(path) { retain { mutableStateOf(current) } }
    val file = if (comment == null) current else held
    SideEffect { held = file }
    val opener = retain(file) { LineOpener(file) }
    val shown = key(path) { shownDiff(file, opener, expandable = readFile != null || opener.text != null) }
    val rows = shown.rows
    val hasHidden = remember(shown.file) {
        countInvisibleCharacters(shown.file.path, file = false) > 0 ||
            shown.file.oldPath?.let { countInvisibleCharacters(it, file = false) > 0 } == true ||
            shown.file.lines.any { countInvisibleCharacters(it.text) > 0 }
    }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val expand = { hidden: HiddenLines, start: Boolean, end: Boolean ->
        scope.launch { opener.open(context, readFile, hidden, start, end) }
        Unit
    }
    // The layout that the list's position is for.
    var placed by key(path) { rememberSaveable { mutableStateOf(false) } }
    val content: @Composable ColumnScope.(Boolean) -> Unit = { wide ->
        val split = wide && style.split
        // The button, a resize and a rotation all change the layout. Keep the line at the top.
        if (rows != null) SideEffect {
            if (placed != split) {
                val top = list.firstVisibleItemIndex
                val target = if (split) rows.indexOfFirst { it.left == top || it.right == top } else rows.getOrNull(top)?.let { it.left ?: it.right }
                if (target != null && target >= 0) list.requestScrollToItem(target)
                placed = split
            }
        }
        val title: @Composable (Modifier) -> Unit = { modifier ->
            Column(modifier) {
                GitMetadataRow(Modifier.fillMaxWidth()) {
                    DiffTitle(file.oldPath?.let(::fileNameText), fileNameText(file.path), Modifier.padding(end = 8.dp))
                    if (file.additions != 0 || file.deletions != 0) LineCounts(file.additions, file.deletions)
                }
                if (hasHidden) Text(stringResource(R.string.git_contains_hidden_characters),
                    style = type.bodySmall, color = colors.contentWarning)
            }
        }
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val buttons = 1 + (if (file.lines.isEmpty()) 0 else (if (split) 0 else 1) + (if (wide) 1 else 0)) + (if (onNext == null) 0 else 1)
            val room = maxWidth - 48.dp * buttons - (if (pane) 64.dp else 32.dp)
            // A panel can be as narrow as the buttons.
            val stacked = room / LocalDensity.current.fontScale < 96.dp
            Column {
                Row(Modifier.fillMaxWidth().padding(end = 16.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    IconButton(onClick = onBack) { Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back)) }
                    if (pane) StatusBadge(file.status)
                    if (stacked) Spacer(Modifier.weight(1f)) else title(Modifier.weight(1f))
                    if (file.lines.isNotEmpty()) Row {
                        if (!split) DiffToggle(style.wraps, { style.wraps = it }, R.drawable.ic_wrap_text, R.string.git_wrap_lines)
                        if (wide) DiffToggle(style.split, style::choose, R.drawable.ic_columns, R.string.git_split_diff)
                    }
                    // A comment that is being written would be lost.
                    if (onNext != null) IconButton(onClick = onNext, enabled = comment == null) {
                        Icon(painterResource(R.drawable.ic_key_down), stringResource(R.string.git_next_file))
                    }
                }
                if (stacked) title(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, bottom = 8.dp))
            }
        }
        HorizontalDivider(color = colors.borderDefault)
        Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
            when {
                file.lines.isEmpty() -> Text(stringResource(R.string.git_no_diff), style = type.bodySmall)
                !expanded && file.large -> OutlinedButton(onClick = { expanded = true }) {
                    Text(stringResource(R.string.git_show_diff))
                }
                !split -> GitDiff(shown, null, style.wraps, pending, comment, editable && comment == null, list, horizontal, opener, expand, onChange)
                rows != null -> GitDiff(shown, rows, true, pending, comment, editable && comment == null, list, horizontal, opener, expand, onChange)
            }
        }
        if (comment != null) GitComment(comment, editable, onChange, onAdd)
        else if (pane) footer()
        // The composer with the comments is hidden here.
        else if (pending.isNotEmpty()) PendingComments(pending.size, onReview)
    }
    val sized: @Composable () -> Unit = {
        BoxWithConstraints {
            val wide = maxWidth >= railThreshold
            Column { content(wide) }
        }
    }
    val detail: @Composable () -> Unit = {
        BackReveal(comment?.reference, onBack, animate = comment == null, destination = if (pane) previewList else null) { frame ->
            if (pane) Column(frame) {
                if (comment == null) heading()
                sized()
            } else Surface(frame, color = colors.surfacePrimary) {
                Box(Modifier.safeDrawingPadding()) { sized() }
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
private fun DiffToggle(checked: Boolean, onChange: (Boolean) -> Unit, icon: Int, label: Int) {
    val colors = CoderTheme.colors
    val state = stringResource(if (checked) R.string.page_filter_on else R.string.threshold_off)
    // TalkBack calls a toggle button a check box.
    IconButton(onClick = { onChange(!checked) }, Modifier.semantics { stateDescription = state },
        colors = if (checked) IconButtonDefaults.iconButtonColors(containerColor = colors.surfaceSelected,
            contentColor = colors.contentPrimary) else IconButtonDefaults.iconButtonColors()) {
        Icon(painterResource(icon), stringResource(label), Modifier.size(20.dp))
    }
}

@Composable
private fun PendingComments(count: Int, onReview: () -> Unit) {
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(pluralStringResource(R.plurals.git_pending_comments, count, count), Modifier.weight(1f).padding(end = 8.dp),
            style = CoderTheme.type.bodySmall)
        TextButton(onClick = onReview) { Text(stringResource(R.string.git_review), style = CoderTheme.type.button) }
    }
}

private val diffWorkDispatcher = Dispatchers.Default.limitedParallelism(2)

@Composable
private fun shownDiff(file: DiffFile, opener: LineOpener, expandable: Boolean): ShownDiff {
    val changed = file.computed(emptyMap()) { words(it).mapKeys { (index, _) -> lines[index] } }
    val text = opener.text
    val opened = opener.opened
    // The last result stays until the next one is ready, so the rows do not flash.
    val shown by produceState(ShownDiff(file), file, expandable, text, opened) {
        value = withContext(diffWorkDispatcher) {
            val (full, hidden) = if (expandable) file.expanded(text, opened) else file to emptyMap()
            ShownDiff(full, hidden, full.splitRows())
        }
    }
    return ShownDiff(shown.file, shown.hidden, shown.rows, changed)
}

// Worked out off the main thread, because a file can have thousands of lines.
@Composable
private fun <T> DiffFile.computed(initial: T, compute: suspend DiffFile.(Context) -> T): T {
    val context = LocalContext.current
    return key(this) { produceState(initial) { value = withContext(diffWorkDispatcher) { compute(context) } }.value }
}

private suspend fun DiffFile.words(context: Context): Map<Int, List<IntRange>> {
    val job = currentCoroutineContext()
    return emphasis(isPlainText = {
        val types = JSONObject(context.assets.open("filetypes.json").bufferedReader().use { it.readText() }).getJSONObject("types")
        listOfNotNull(path, oldPath).all { types.fileLanguage(it) == null }
    }, { _ -> job.ensureActive() })
}

@Composable
private fun GitDiff(shown: ShownDiff, split: List<SplitRow>?, wraps: Boolean, pending: List<LineComment>, comment: LineComment?, editable: Boolean,
    list: LazyListState, horizontal: ScrollState, opener: LineOpener, onExpand: (HiddenLines, start: Boolean, end: Boolean) -> Unit,
    onSelect: (LineComment) -> Unit) {
    val file = shown.file
    val markers = remember(file, pending) { file.markedLines(pending) }
    val selection = remember(file, comment?.reference) { file.markedLines(listOfNotNull(comment)) }
    var drag by remember(file) { mutableStateOf<IntRange?>(null) }
    val select by rememberUpdatedState(onSelect)
    val range = if (!editable) Modifier else Modifier.pointerInput(file, split) {
        var left = false
        fun line(y: Float): Int? {
            val row = list.layoutInfo.visibleItemsInfo.firstOrNull { y >= it.offset && y < it.offset + it.size }?.index
            return if (split == null || row == null) row else if (left) split[row].left else split[row].right
        }
        var start: Int? = null
        var end: Int? = null
        detectDragGesturesAfterLongPress(onDragStart = { position ->
            left = position.x < size.width / 2
            start = line(position.y)?.takeIf { file.lines[it].number != null }
            end = start
            drag = start?.let { it..it }
        }, onDragCancel = { drag = null }, onDragEnd = {
            val from = start
            val to = end
            if (from != null && to != null) file.reference(from, to, left.takeIf { split != null })?.let { select(LineComment(it)) }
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
            @Composable
            fun side(index: Int, modifier: Modifier, old: Boolean? = null) {
                val line = file.lines[index]
                val number = when (old) { true -> line.oldNumber; false -> line.newNumber; null -> line.number }
                val click = if (editable && number != null) Modifier.clickable {
                    file.reference(index, index, old)?.let { onSelect(LineComment(it)) }
                } else Modifier
                GitLine(line, index in markers, index in selection || drag?.contains(index) == true,
                    modifier.heightIn(min = height).then(click), shown.words[line].orEmpty(), wraps, number)
            }
            // The row that stands for the lines the diff leaves out, if they can open.
            @Composable
            fun hidden(index: Int): Boolean {
                val lines = shown.hidden[index] ?: return false
                HiddenLinesRow(lines, Modifier.width(width), loading = lines == opener.loading, opener.failure?.takeIf { it.at == lines }) { start, end -> onExpand(lines, start, end) }
                return true
            }
            // On one node TalkBack would scroll sideways at the last visible line.
            if (split == null) Box(Modifier.fillMaxSize().then(if (wraps) Modifier else Modifier.horizontalScroll(horizontal))) {
                LazyColumn(Modifier.fillMaxSize().then(range), state = list) {
                    items(file.lines.size) { if (!hidden(it)) side(it, if (wraps) Modifier.width(width) else Modifier.widthIn(min = width)) }
                }
            } else LazyColumn(Modifier.fillMaxSize().then(range), state = list) {
                items(split) { (left, right) ->
                    if (left != null && file.lines[left].number == null) {
                        if (!hidden(left)) side(left, Modifier.fillMaxWidth())
                    }
                    else Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
                        val half = Modifier.weight(1f).fillMaxHeight()
                        val missing = half.background(CoderTheme.colors.surfaceSecondary)
                        if (left == null) Spacer(missing) else side(left, half, old = true)
                        VerticalDivider(color = CoderTheme.colors.borderDefault)
                        if (right == null) Spacer(missing) else side(right, half, old = false)
                    }
                }
            }
        }
    }
}

@Composable
internal fun InlineFileDiff(file: DiffFile) {
    val height = with(LocalDensity.current) { CoderTheme.type.diff.lineHeight.toDp() }
    val words = file.computed(emptyMap()) { words(it) }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        BoxWithConstraints(Modifier.fillMaxWidth().heightIn(max = height * 6)) {
            val width = maxWidth
            SelectionContainer {
                Box(Modifier.horizontalScroll(rememberScrollState())) {
                    LazyColumn {
                        itemsIndexed(file.lines) { index, line ->
                            GitLine(line, marked = false, selected = false, Modifier.widthIn(min = width).heightIn(min = height), words[index].orEmpty())
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun GitLine(line: DiffLine, marked: Boolean, selected: Boolean, modifier: Modifier, words: List<IntRange>,
    wraps: Boolean = false, number: Int? = line.number) {
    val colors = CoderTheme.colors
    // Untrimmed, so a wrapped line keeps its distance from the next one.
    val style = CoderTheme.type.diff.copy(lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None))
    val background = when {
        selected -> colors.surfaceSelected
        line.kind == '+' -> colors.gitAddedSurface
        line.kind == '-' -> colors.gitDeletedSurface
        number == null -> colors.surfaceSecondary
        else -> colors.surfacePrimary
    }
    val sign = when (line.kind) { '-' -> "−"; '+' -> "+"; else -> " " }
    val shown = remember(line.text) { shownText(line.text) }
    val label = number?.let { stringResource(R.string.git_line_number, it) + " $sign $shown" } ?: shown
    Row(modifier.clearAndSetSemantics { contentDescription = label }.background(background).drawBehind {
        if (marked || selected) drawRect(colors.contentLink, size = Size(3.dp.toPx(), size.height))
    }.padding(horizontal = 6.dp), verticalAlignment = if (wraps) Alignment.Top else Alignment.CenterVertically) {
        if (number != null) {
            Text(number.toString(), style = style, modifier = Modifier.widthIn(min = 34.dp), textAlign = TextAlign.End,
                color = colors.contentSecondary, softWrap = false)
            Text(sign, style = style, modifier = Modifier.widthIn(min = 16.dp), textAlign = TextAlign.Center,
                color = if (line.kind == '-') colors.gitDeleted else colors.gitAdded)
        }
        val emphasis = if (line.kind == '-') colors.gitDeletedEmphasis else colors.gitAddedEmphasis
        val text = remember(shown, words, emphasis) {
            AnnotatedString(shown, words.map { AnnotatedString.Range(SpanStyle(background = emphasis), it.first, it.last + 1) })
        }
        Text(text, style = style, color = if (number == null) colors.contentSecondary else colors.contentPrimary, softWrap = wraps)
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
