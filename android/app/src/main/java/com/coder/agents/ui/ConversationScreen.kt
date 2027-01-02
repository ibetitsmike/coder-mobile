package com.coder.agents.ui

import android.content.Context
import android.widget.Toast
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.automations.AutomationRef
import com.coder.agents.chats.ChatStatus
import com.coder.agents.conversation.*
import com.coder.agents.git.GitPanel
import com.coder.agents.ui.theme.CoderTheme
import java.time.Duration
import java.time.Instant
import java.time.format.DateTimeParseException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

internal val LocalOpenChat = compositionLocalOf<((String) -> Unit)?> { null }
internal val LocalOpenAutomation = compositionLocalOf<((AutomationRef) -> Unit)?> { null }
internal val LocalOpenWorkspace = compositionLocalOf<((String) -> Unit)?> { null }

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ConversationRoute(feed: ConversationFeed, onBack: () -> Unit, actions: ChatActionState,
    width: Dp, list: @Composable (Boolean) -> Unit, unread: Int, onChat: (String) -> Unit,
    onOpenWorkspace: (String) -> Unit, speaking: Boolean = false, onSpeaking: () -> Unit = {},
    onOpenAutomation: (AutomationRef) -> Unit = {},
    // The page under the chat is not in the list beside it, so the arrow stays.
    fromPage: Boolean = false) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var opensBeside by remember { mutableStateOf(false) }
    var typingInPanel by remember { mutableStateOf(false) }
    LaunchedEffect(feed, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            feed.previews?.published?.collect { messages ->
                if (opensBeside) feed.previews.addPublished(messages, feed.view.value, typingInPanel)
            }
        }
    }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(feed, lifecycle, retry) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { feed.run() }
    }
    val view by feed.view.collectAsState()
    val online by feed.session.online.collectAsState()
    LaunchedEffect(online) { if (online && feed.view.value.failure == LoadFailure.Failed) retry++ }
    val pick = rememberFilePicker(view.canAttach, view.composer.draft.files,
        feed::edit, feed::upload)
    var focusComposer by remember { mutableStateOf(false) }
    var writing by remember { mutableStateOf(false) }
    val panel = feed.git.panel.collectAsState().value
    val chat = view.record?.summary
    val focus = LocalFocusManager.current
    // A focused editor would open the keyboard again when the app returns.
    val imeVisible by rememberUpdatedState(WindowInsets.isImeVisible)
    LifecycleResumeEffect(feed) { onPauseOrDispose { if (!imeVisible) focus.clearFocus() } }
    val place = rememberSaveable(feed.id, saver = PanelPlace.saver) { PanelPlace() }
    SideEffect { place.unread = unread }
    if (panel == null) LaunchedEffect(place) { place.reset() }
    val panelContent = if (panel == null || chat == null) null else {
        gitPanelContent(feed, view, chat, panel, onOpenWorkspace, place) { focusComposer = true }
    }
    val voice = rememberVoiceHost(feed)
    if (speaking) LaunchedEffect(feed) {
        voice.open?.invoke()
        onSpeaking()
    }
    // The workspace whose sheet is open. A chat that moves to another one closes it.
    var openWorkspace by rememberSaveable { mutableStateOf<String?>(null) }
    val stop = { feed.submit(Submission.Interrupt) }
    val keyboard = {
        voice.close()
        focusComposer = true
    }
    val shown = panel?.tab?.takeIf { it in feed.panelTabs(view) }
    LaunchedEffect(place, shown) { place.shows(shown) }
    val full = place.full && shown?.hasFullSize == true
    val widths = LocalPaneWidths.current
    DisposableEffect(widths, full) {
        widths.panelFull = full
        onDispose { widths.panelFull = false }
    }
    val replacesList = width >= railThreshold && panelContent != null && !(LocalFitsTrio.current && !widths.listHidden)
    fun togglePanel() {
        focus.clearFocus()
        feed.git.panel.update { if (it == null) GitPanel(tab = feed.panelTab) else null }
    }
    KeyShortcuts {
        when {
            it == KeyShortcut.Panel && chat != null -> togglePanel()
            it == KeyShortcut.Stop && view.canInterrupt -> stop()
            else -> return@KeyShortcuts false
        }
        true
    }
    val wide = width >= railThreshold
    BackKeys(onBack.takeIf { wide && fromPage }, chat = true, smaller = { place.full = false }.takeIf { wide && full },
        closePanel = ::togglePanel.takeIf { wide && panelContent != null })
    val fade = remember { Animatable(if (width >= railThreshold) 0f else 1f) }
    LaunchedEffect(feed) { fade.animateTo(1f, tween(150)) }
    val linked = view.record?.linkedFiles
    val evicted = remember(view.history?.messages, linked) {
        if (linked.isNullOrEmpty()) emptySet() else evictedChatFiles(view.history?.messages.orEmpty().flatMap { it.fileIds }, linked)
    }
    // Outlives a rotation and a failed first load.
    val questionDraft = retain(feed) { mutableStateOf<QuestionDraft?>(null) }
    val imageConsent = retain(feed) { mutableStateSetOf<MarkdownImageConsent>() }
    val renders = retain(feed) { RenderCache() }
    ChatAttachments(feed, evicted, onShowInChat = {
        if (full) place.full = false else if (!opensBeside) feed.git.panel.value = null
        feed.wantedMessage.value = it
    }) {
        CompositionLocalProvider(LocalOpenChat provides onChat, LocalOpenAutomation provides onOpenAutomation,
            LocalOpenWorkspace provides onOpenWorkspace, LocalImageConsent provides imageConsent, LocalRenderCache provides renders) {
            AgentPanes(width, true, list, chat = { split ->
                Box(Modifier.graphicsLayer { alpha = fade.value }) {
                    val showList = LocalShowList.current
                    ConversationScreen(view, onBack.takeUnless { split && !fromPage || showList != null }, onList = showList, onRetry = { retry++ }, onOlder = feed::older, feed = feed, offline = !online,
                        onPanel = if (chat == null) null else ::togglePanel, panelOpen = panelContent != null, onClosePanel = if (replacesList) ::togglePanel else null, unread = unread,
                        writing = writing && imeVisible,
                        onActions = if (chat != null && feed.id !in actions.pending) ({ actions.show(feed.id) }) else null,
                        onWorkspace = {
                            focus.clearFocus()
                            openWorkspace = view.record?.workspaceId
                        }) {
                        view.capacity?.takeIf { view.queuedForCapacity }?.let { CapacityCallout(it, feed.origin) }
                        if (voice.mode != null && width >= railThreshold) {
                            VoiceModePanel(voice.mode, view, stop, voice.close, keyboard)
                            return@ConversationScreen
                        }
                        Column(Modifier.givesWay(writing && imeVisible, smallestCard)) {
                            WorkspaceRequestCard(view, feed::submit)
                            PinnedQuestions(view, feed::submit, questionDraft)
                        }
                        Column(Modifier.onFocusChanged { writing = it.hasFocus }) {
                            ComposerBar(view, feed, pick, if (focusComposer) ({ focusComposer = false }) else null, voice.open, offline = !online)
                        }
                    }
                }
            }, panel = panelContent, full = full, onAutoOpenLayout = { beside, panelHasFocus ->
                opensBeside = beside && chat != null
                typingInPanel = panelHasFocus
            })
            openWorkspace?.takeIf { it == view.record?.workspaceId }?.let { id ->
                ChatWorkspaceSheet(feed, view, id, onView = { onOpenWorkspace(id) }) { openWorkspace = null }
            }
            if (voice.mode != null && width < railThreshold) VoiceModeDialog(voice.mode, view, stop, voice.close, keyboard)
        }
    }
}

@Composable
private fun statusAnnouncement(chatId: String?, status: ChatStatus?): String? {
    var previous by remember(chatId) { mutableStateOf<ChatStatus?>(null) }
    val finished = remember(chatId, status) { previous == ChatStatus.Running && status?.finished == true }
    SideEffect { previous = status }
    return if (finished) stringResource(R.string.conversation_finished) else null
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ConversationScreen(view: ConversationView, onBack: (() -> Unit)?, onRetry: () -> Unit, onOlder: () -> Unit,
    onPanel: (() -> Unit)? = null, panelOpen: Boolean = false, onClosePanel: (() -> Unit)? = null, unread: Int = 0, onList: (() -> Unit)? = null,
    feed: ConversationFeed? = null, offline: Boolean = false, onActions: (() -> Unit)? = null,
    onWorkspace: () -> Unit = {}, writing: Boolean = false, composer: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    // Keep composition in reading order. LazyColumn clamps the initial index to the last item.
    val thread = rememberLazyListState(initialFirstVisibleItemIndex = Int.MAX_VALUE)
    val threadState = rememberSaveableStateHolder()
    Column(Modifier.fillMaxSize().screenInsets()) {
        TopAppBar(
            modifier = Modifier.givesWay(writing, chatHeader),
            windowInsets = WindowInsets(0),
            navigationIcon = {
                // Either button stands where the list is hidden, and with it its unread chats.
                val unreadBadge: @Composable BoxScope.() -> Unit = { UnreadBadge(unread) }
                if (onClosePanel != null) BadgedBox(unreadBadge, Modifier.padding(horizontal = 4.dp)) {
                    RoundButton(R.drawable.ic_back, stringResource(R.string.git_close), onClick = onClosePanel)
                } else if (onList != null) IconButton(onClick = onList) {
                    BadgedBox(unreadBadge) { Icon(painterResource(R.drawable.ic_chat_list), stringResource(R.string.git_show_list)) }
                } else if (onBack != null) BackButton(onBack)
            },
            actions = {
                val wide = LocalWideHeader.current != null
                val panelLabel = stringResource(if (panelOpen) R.string.git_close else R.string.git_open)
                if (!wide && onPanel != null) IconButton(onClick = { onPanel() },
                    colors = if (panelOpen) IconButtonDefaults.iconButtonColors(containerColor = colors.surfaceSelected,
                        contentColor = colors.contentPrimary) else IconButtonDefaults.iconButtonColors()) {
                    Icon(painterResource(R.drawable.ic_git_panel), panelLabel)
                }
                if (onActions != null) IconButton(onClick = onActions) {
                    Icon(painterResource(R.drawable.ic_more), stringResource(R.string.action_more))
                }
                if (wide && onPanel != null && onClosePanel == null) RoundButton(R.drawable.ic_git_panel, panelLabel, filled = panelOpen, onClick = onPanel)
            },
            title = {
                Column {
                    val open = LocalOpenChat.current
                    val parent = view.record?.summary?.parentId
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (open != null && parent != null && view.parentTitle != null) {
                            TextButton(onClick = { open(parent) }, modifier = Modifier.fillMaxWidth(0.4f),
                                contentPadding = PaddingValues(0.dp)) {
                                Text(view.parentTitle, Modifier.weight(1f, fill = false), style = type.listSupporting,
                                    color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp),
                                    tint = colors.contentSecondary)
                            }
                        }
                        Text(view.record?.title.orEmpty(), style = type.barTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (view.status != null || view.wasWorking) {
                        val status = view.shownStatus
                        val label = status?.let { shownChatStatus(it) ?: it.wire }
                            ?: stringResource(R.string.conversation_was_working)
                        val announcement = statusAnnouncement(feed?.id, status)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(label, Modifier.semantics {
                                liveRegion = LiveRegionMode.Polite
                                if (announcement != null) stateDescription = announcement
                            },
                                style = type.listSupporting, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                color = when (status) {
                                    ChatStatus.Running -> colors.contentSuccess
                                    ChatStatus.Error -> colors.contentDestructive
                                    else -> colors.contentSecondary
                                })
                            view.workspaceName?.let { name ->
                                Text(" · ", Modifier.clearAndSetSemantics {}, style = type.listSupporting, color = colors.contentSecondary)
                                Row(Modifier.clickable(role = Role.Button, onClickLabel = stringResource(R.string.ws_actions),
                                    onClick = onWorkspace), verticalAlignment = Alignment.CenterVertically) {
                                    Text(name, Modifier.weight(1f, fill = false), style = type.listSupporting,
                                        color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                                        Modifier.size(12.dp).graphicsLayer { rotationZ = 90f }, tint = colors.contentSecondary)
                                }
                            }
                        }
                    }
                }
            },
        )
        if (offline && view.history != null) OfflineLine(view.copiedAt,
            Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
        Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
            when {
                view.failure == LoadFailure.Missing -> Text(stringResource(R.string.conversation_missing), style = type.body)
                view.failure == LoadFailure.Failed -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(stringResource(if (offline) R.string.offline_action else R.string.conversation_failed), style = type.heading)
                    Text(stringResource(if (offline) R.string.offline_chat else R.string.conversation_error), style = type.body)
                    TextButton(onClick = onRetry) { Text(stringResource(R.string.conversation_retry)) }
                }
                view.history == null -> CoderSpinner()
                else -> threadState.SaveableStateProvider("thread") {
                    ConversationThread(view, view.history, onOlder, feed, thread, offline)
                }
            }
        }
        composer()
    }
}

internal const val threadEnd = "end"

private data class ThreadAnchor(val key: Any, val offset: Int)

private enum class ThreadContent { Row, Tool, Text }

// An older page can change the key of a text step.
private val anchors = setOf(ThreadContent.Row, ThreadContent.Tool)

@Composable
private fun BoxScope.ConversationThread(view: ConversationView, history: ConversationState, onOlder: () -> Unit, feed: ConversationFeed?, list: LazyListState, offline: Boolean) {
    val live = if (view.status == ChatStatus.Error) MessageContent() else history.shownLive
    val receipts = remember(history.resetVersion) { ReceiptCache() }
    var expandedWork by rememberSaveable(history.resetVersion) { mutableStateOf(emptyMap<String, Boolean>()) }
    var keptWork by rememberSaveable(history.resetVersion) { mutableStateOf(emptyList<String>()) }
    val newest = history.messages.lastOrNull()?.id
    val missingPrompt = rememberSaveable(newest) {
        history.hasMore && history.messages.none { it.role == "user" }
    }
    val hasLive = live.blocks.isNotEmpty()
    val compacting = live.blocks.any { it is MessageBlock.Tool && it.name == "chat_summarized" }
    val callout = history.retry != null || view.notice != null
    val transcript = remember(history.messages, history.pending, history.hasMore, view.status, hasLive, compacting, callout, keptWork) {
        Transcript(history.shownMessages, view.status, compacting = compacting, hasMore = history.hasMore,
            hasLive = hasLive, callout = callout, kept = keptWork.toSet(), streamAfter = newest.takeIf { missingPrompt })
    }
    val tools = remember(transcript, live.results) { transcript.tools(live.results) }
    val rows = remember(transcript, live) { transcript.rows(live, tools) }
    val items = remember(rows, expandedWork) {
        rows.threadItems { row -> row.expansionKeys.asReversed().firstNotNullOfOrNull { expandedWork[it] } == true }
    }
    val neighbors = remember(rows) { rows.messageNeighbors() }
    val working = rows.any { it.working }
    val quietView = remember(view) { view.forRows(live = false) }
    val liveView = remember(view) { view.forRows(live = true) }
    val scope = rememberCoroutineScope()
    var follow by rememberSaveable { mutableStateOf(true) }
    // The work the user opened last, which stays in view until they scroll.
    var opened by rememberSaveable { mutableStateOf<String?>(null) }
    var revealing by remember { mutableStateOf(false) }
    val openedWork by rememberUpdatedState(opened?.let { items.openedWork(it, view.active) })
    var lastScroll by rememberSaveable { mutableIntStateOf(0) }
    var anchor by remember(history.resetVersion) { mutableStateOf<ThreadAnchor?>(null) }
    // The message whose previous one is still on an older page.
    var jumpFrom by remember(history.resetVersion) { mutableStateOf<String?>(null) }
    val wantedMessage = feed?.wantedMessage?.collectAsState()?.value
    fun stopJump() {
        jumpFrom = null
        feed?.wantedMessage?.value = null
    }
    fun earlier() {
        // A prepend can grow the first read group upward. Pin a later visible row instead.
        anchor = if (jumpFrom == null && wantedMessage == null && list.canScrollForward) {
            list.layoutInfo.visibleItemsInfo.lastOrNull { it.contentType in anchors }
                ?.let { ThreadAnchor(it.key, it.offset) }
        } else null
        onOlder()
    }
    LaunchedEffect(list, history.resetVersion) {
        snapshotFlow { list.isScrollInProgress to list.layoutInfo }.collect { (scrolling, layout) ->
            if (layout.totalItemsCount == 0) return@collect
            if (scrolling) anchor = null
            if (scrolling && !revealing) opened = null
            if (opened != null) return@collect
            if (scrolling || !list.canScrollForward) follow = !list.canScrollForward
            else if (follow) list.requestScrollToItem(layout.totalItemsCount - 1)
        }
    }
    val largestStep = with(LocalDensity.current) { 40.dp.toPx() }
    LaunchedEffect(list, opened) {
        if (opened == null) return@LaunchedEffect
        // The steps are in the layout from the next frame on.
        withFrameNanos { }
        snapshotFlow { openedWork?.takeIf { list.layoutInfo.distance(it) > 0 } }.collect { work ->
            if (work == null) return@collect
            revealing = true
            try {
                list.reveal(work, largestStep)
            } finally {
                revealing = false
            }
        }
    }
    LaunchedEffect(view.composer.scroll) {
        if (view.composer.scroll > lastScroll) {
            opened = null
            stopJump()
            follow = true
            list.requestScrollToItem(Int.MAX_VALUE)
        }
        lastScroll = view.composer.scroll
    }
    val start = history.messages.firstOrNull()?.id
    LaunchedEffect(start, history.resetVersion, view.paging, history.hasMore, offline) {
        if (view.paging != Paging.Ready) return@LaunchedEffect
        anchor?.let { (key, offset) ->
            val index = items.indexOfFirst { it.key == key }
            if (index >= 0 && !follow) list.scrollToItem(index, -offset)
            anchor = null
        }
        if (history.hasMore && start != null && !offline) {
            withFrameNanos { }
            snapshotFlow { list.canScrollBackward }.collect { canScroll -> if (!canScroll) earlier() }
        }
    }
    val showOlder = view.paging != Paging.Ready || offline && history.hasMore
    val messageIndex by rememberUpdatedState { key: String ->
        val index = items.indexOfFirst { it.key == key }
        if (index < 0 || !showOlder) index else index + 1
    }
    fun jumpTo(key: String) {
        stopJump()
        follow = false
        scope.launch {
            val index = messageIndex(key)
            if (index < 0) return@launch
            list.animateScrollToItem(index)
            // An older page can land during the animation.
            val moved = messageIndex(key)
            if (moved >= 0 && moved != index) list.scrollToItem(moved)
        }
    }
    fun jumpToOlder(from: String) {
        stopJump()
        jumpFrom = from
        anchor = null
        follow = false
        scope.launch { list.animateScrollToItem(0) }
    }
    fun jumpToLatest() {
        scope.launch {
            stopJump()
            list.animateScrollToItem((list.layoutInfo.totalItemsCount - 1).coerceAtLeast(0))
            follow = true
            list.requestScrollToItem(Int.MAX_VALUE)
        }
    }
    KeyShortcuts {
        when (it) {
            KeyShortcut.Top -> {
                stopJump()
                follow = false
                scope.launch { list.animateScrollToItem(0) }
            }
            KeyShortcut.Latest -> jumpToLatest()
            else -> return@KeyShortcuts false
        }
        true
    }
    LaunchedEffect(jumpFrom, neighbors, start, view.paging) {
        val from = jumpFrom ?: return@LaunchedEffect
        val previous = neighbors[from]?.previous
        when {
            previous != null -> {
                list.scrollToItem(messageIndex(previous))
                jumpFrom = null
            }
            view.paging == Paging.Ready && history.hasMore -> earlier()
            view.paging != Paging.Loading -> jumpFrom = null
        }
    }
    LaunchedEffect(list) {
        list.interactionSource.interactions.collect { if (it is DragInteraction.Start) stopJump() }
    }
    LaunchedEffect(wantedMessage, start, view.paging, offline) {
        val message = wantedMessage ?: return@LaunchedEffect
        when {
            history.messages.any { it.id == message } -> rows.rowWithFiles(message, history.messages).let { if (it == null) stopJump() else jumpTo(items.itemWithFiles(it)) }
            view.paging == Paging.Ready && history.hasMore && !offline -> {
                follow = false
                // Shows that earlier messages load.
                list.scrollToItem(0)
                earlier()
            }
            view.paging != Paging.Loading -> stopJump()
        }
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val notice = when {
        view.notice == StreamNotice.Malformed -> stringResource(R.string.conversation_malformed)
        view.notice == StreamNotice.Reconnecting && !offline -> stringResource(R.string.conversation_disconnected)
        view.status == ChatStatus.Error || history.retry != null -> null
        view.status == ChatStatus.Interrupting -> stringResource(R.string.conversation_interrupting)
        view.status == ChatStatus.Running && !working && live.blocks.isEmpty() && !transcript.hasPending(live) -> stringResource(R.string.thinking)
        else -> null
    }
    val failure = if (notice == null && view.status == ChatStatus.Error)
        history.error?.takeIf { it.message != null } ?: view.record?.error ?: TurnError(null) else null
    val retry = history.retry.takeIf { notice == null && failure == null }
    if (rows.isEmpty() && notice == null && failure == null && retry == null && view.paging == Paging.Ready) {
        Text(stringResource(R.string.conversation_empty), Modifier.padding(16.dp), color = colors.contentSecondary, style = type.prose)
        return
    }
    val editingId = view.composer.editing?.historyId
    val editingIndex = remember(items, editingId) {
        if (editingId == null) -1 else items.indexOfFirst { it is ThreadItem.Row && it.row.editableId == editingId }
    }
    // The thread takes the focus only from Escape, for Space, so Tab does not stop at it.
    val threadFocus = remember { FocusRequester() }
    var takesFocus by remember { mutableStateOf(false) }
    var focused by remember { mutableStateOf(false) }
    val wide = !compactWindow()
    val keys = LocalShortcutHandlers.current
    KeyShortcuts {
        when (it) {
            KeyShortcut.Escape -> {
                // An open panel closes first.
                if (!wide || !keys.typing() && feed?.git?.panel?.value != null) return@KeyShortcuts false
                takesFocus = true
                threadFocus.requestFocus()
            }
            KeyShortcut.PageDown, KeyShortcut.PageUp -> {
                if (!focused) return@KeyShortcuts false
                stopJump()
                val page = list.layoutInfo.viewportSize.height.toFloat()
                scope.launch { list.animateScrollBy(if (it == KeyShortcut.PageDown) page else -page) }
            }
            else -> return@KeyShortcuts false
        }
        true
    }
    LazyColumn(Modifier.fillMaxSize().onFocusChanged {
        focused = it.hasFocus
        if (!it.isFocused) takesFocus = false
    }.focusRequester(threadFocus).focusProperties { canFocus = takesFocus }.focusable(), state = list,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp)) {
        if (showOlder) item(key = "older") {
            Box(Modifier.fillMaxWidth().padding(bottom = 12.dp), contentAlignment = Alignment.Center) {
                if (offline) Text(stringResource(
                    if (history.turnStartId != null && start != null && history.turnStartId < start) R.string.offline_steps else R.string.offline_older),
                    style = type.bodySmall, color = colors.contentSecondary)
                else if (view.paging == Paging.Failed) TextButton(onClick = ::earlier) {
                    Text(stringResource(R.string.conversation_retry_older))
                } else Text(stringResource(R.string.conversation_older), style = type.bodySmall, color = colors.contentSecondary)
            }
        }
        itemsIndexed(items, key = { _, item -> item.key }, contentType = { _, item ->
            when (item) {
                is ThreadItem.Row -> ThreadContent.Row
                is ThreadItem.Step -> if (item.isTool) ThreadContent.Tool else ThreadContent.Text
            }
        }) { index, item ->
            val dimmed = editingIndex >= 0 && index > editingIndex
            val modifier = if (dimmed) Modifier.graphicsLayer { alpha = 0.4f }
                .focusProperties { canFocus = false }.clearAndSetSemantics {} else Modifier
            // Padding, not a list arrangement: the items of one card must touch.
            Box(Modifier.padding(bottom = if (item.joined) 0.dp else 12.dp).then(modifier)) {
                val blocks = when (item) {
                    is ThreadItem.Row -> item.row.blocks
                    is ThreadItem.Step -> item.blocks
                }
                val rowView = if (blocks.readsLive) liveView else quietView
                val rowTools = transcript.toolsFor(blocks, tools)
                when (item) {
                    is ThreadItem.Row -> {
                        val row = item.row
                        val keep = { if (row.key !in keptWork) keptWork = keptWork + row.key }
                        val near = neighbors[row.key]
                        val previous = near?.previous?.let { { jumpTo(it) } }
                            ?: if (near != null && history.hasMore) ({ jumpToOlder(row.key) }) else null
                        val next = near?.next?.let { { jumpTo(it) } }
                        ConversationRow(item, rowView, transcript, rowTools, feed, receipts, keep, previous, next) {
                            if (!item.expanded) follow = false
                            opened = if (item.expanded) null else row.expansionKeys.first()
                            keep()
                            expandedWork = expandedWork + row.expansionKeys.associateWith { !item.expanded }
                        }
                    }
                    is ThreadItem.Step -> ReceiptStep(item, rowView, transcript, rowTools, feed)
                }
                if (dimmed) Box(Modifier.matchParentSize().pointerInput(Unit) { detectTapGestures {} })
            }
        }
        if (notice != null) item(key = "notice") {
            Column(Modifier.padding(bottom = 12.dp)) {
                Text(notice, Modifier.shimmer(view.notice == null), style = type.bodySmall,
                    color = if (view.notice == StreamNotice.Malformed) colors.contentDestructive else colors.contentSecondary)
            }
        }
        if (failure != null || retry != null) item(key = "failure") {
            if (failure != null) FailureCard(failure) else RetryCard(requireNotNull(retry)) { RetryInfo(it) }
        }
        // A tall last message needs a separate end target. A zero-height target can drop out
        // of the visible items on remeasure and keep triggering another scroll.
        item(key = threadEnd) { Spacer(Modifier.height(1.dp)) }
    }
    // Growing text can overflow for one layout pass before the follow scroll lands.
    if (!follow && list.canScrollForward) {
        FilledIconButton(onClick = ::jumpToLatest,
            modifier = Modifier.align(Alignment.BottomCenter).padding(8.dp).size(48.dp)) {
            Icon(painterResource(R.drawable.ic_up), stringResource(R.string.conversation_end), Modifier.graphicsLayer { rotationZ = 180f })
        }
    }
}

internal data class RetryTick(val seconds: Long, val delayMillis: Long)

internal fun retryTick(now: Instant, deadline: Instant): RetryTick? {
    val left = Duration.between(now, deadline)
    if (left.isNegative || left.isZero) return null
    return if (left.nano == 0) RetryTick(left.seconds, 1_000L)
    else RetryTick(left.seconds + 1, (left.nano + 999_999L) / 1_000_000L)
}

@Composable
private fun RetryInfo(retry: TurnRetry) {
    val seconds by produceState(0L, retry.retryingAt) {
        value = 0L
        val deadline = try {
            Instant.parse(retry.retryingAt?.trim() ?: return@produceState)
        } catch (_: DateTimeParseException) {
            return@produceState
        }
        while (true) {
            val tick = retryTick(Instant.now(), deadline) ?: break
            value = tick.seconds
            delay(tick.delayMillis)
        }
        value = 0L
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        if (seconds > 0) Text(stringResource(R.string.conversation_retry_in, seconds), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        Text(stringResource(R.string.conversation_attempt, retry.attempt), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun ConversationRow(item: ThreadItem.Row, view: ConversationView, transcript: Transcript, tools: Transcript.Tools,
    feed: ConversationFeed?, receipts: ReceiptCache, keep: () -> Unit, onPrevious: (() -> Unit)?, onNext: (() -> Unit)?, toggle: () -> Unit) {
    val row = item.row
    val colors = CoderTheme.colors
    val style = if (row.role == "system") Modifier.border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp)).padding(12.dp)
        else Modifier
    Column(Modifier.fillMaxWidth().then(style), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (row.steps) {
            ReceiptCard(item, receipts.summary(row, transcript, tools), transcript, tools, view.history?.shownLive ?: MessageContent(),
                view.composer.mcp.enabled, toggle, Modifier.onFocusChanged { if (it.hasFocus) keep() })
        } else {
            val groups = remember(row.blocks) { row.blocks.groupedReads() }
            val files = remember(row.blocks) { row.blocks.mapNotNull { (it as? MessageBlock.Reference)?.attachment } }
            groups.forEachIndexed { index, group ->
                val block = group.last()
                key(if (block is MessageBlock.Tool) block.id else index) {
                    if (row.role == "user" && block is MessageBlock.Text) {
                        CompositionLocalProvider(LocalPortForwardHost provides view.portForwardHost,
                            LocalTranscriptMessage provides row.messageId) {
                            UserBubble(block.value, row.editableId != null && row.editableId == view.composer.editing?.historyId, row.copyText)
                        }
                    } else if (row.role != "user" || block !is MessageBlock.Reference || block.attachment == null && block.upload == null) {
                        ConversationBlock(group, row.messageId, row.endsLive && index == groups.lastIndex, view, transcript, tools, feed, files,
                            row.copyText)
                    }
                }
            }
        }
        if (row.role == "user") UserAttachments(row.blocks)
        val editId = row.editableId?.takeIf { feed != null && view.historyDraft(it) != null }
        val pills = row.pills.takeIf { !item.joined }
        val jumps = onPrevious != null || onNext != null
        if (row.copyText != null || pills != null || editId != null || jumps) {
            FinishedTooltip(row.finished) { FlowRow(Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp, if (row.role == "user") Alignment.End else Alignment.Start),
                itemVerticalAlignment = Alignment.CenterVertically) {
                if (editId != null && feed != null) IconButton(onClick = { feed.editHistory(editId) }) {
                    Icon(painterResource(R.drawable.ic_queue_edit), stringResource(R.string.conversation_edit),
                        Modifier.size(20.dp), tint = colors.contentSecondary)
                }
                row.copyText?.let { CopyButton(it, stringResource(R.string.conversation_copy)) }
                if (jumps) {
                    JumpButton(R.string.conversation_previous, up = true, onPrevious)
                    JumpButton(R.string.conversation_next, up = false, onNext)
                }
                if (pills != null) TurnPillButtons(pills)
            } }
        }
    }
}

@Composable
private fun JumpButton(label: Int, up: Boolean, onClick: (() -> Unit)?) {
    IconButton(onClick = { onClick?.invoke() }, enabled = onClick != null) {
        Icon(painterResource(R.drawable.ic_chevron_up), stringResource(label),
            Modifier.size(20.dp).graphicsLayer { rotationZ = if (up) 0f else 180f },
            tint = CoderTheme.colors.contentSecondary.copy(alpha = if (onClick == null) 0.38f else 1f))
    }
}

@Composable
private fun ReceiptStep(step: ThreadItem.Step, view: ConversationView, transcript: Transcript, tools: Transcript.Tools,
    feed: ConversationFeed?) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.receiptSurface(step.working, top = false, bottom = !step.joined)
            .padding(start = 12.dp, end = 12.dp, bottom = if (step.joined) 0.dp else 4.dp)) {
            CompositionLocalProvider(LocalInsideReceipt provides true) {
                ConversationBlock(step.blocks, messageId = null, step.endsLive, view, transcript, tools, feed)
            }
        }
        if (step.pills != null) FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp),
            itemVerticalAlignment = Alignment.CenterVertically) {
            TurnPillButtons(step.pills)
        }
    }
}

@Composable
private fun TurnPillButtons(pills: TurnPills) {
    if (pills.attachments.isNotEmpty()) TurnAttachments(pills.attachments)
    if (pills.sources.isNotEmpty()) Sources(pills.sources)
    if (pills.finished != null) TurnTime(pills.finished)
}

@Composable
private fun ConversationBlock(group: List<MessageBlock>, messageId: Long?, endsLive: Boolean, view: ConversationView,
    transcript: Transcript, tools: Transcript.Tools, feed: ConversationFeed?,
    files: List<ChatAttachment> = emptyList(), copied: String? = null) {
    when (val block = group.last()) {
        MessageBlock.Citations -> Unit
        is MessageBlock.Text -> CompositionLocalProvider(LocalPortForwardHost provides view.portForwardHost,
            LocalTranscriptMessage provides messageId) {
            val streaming = block.live && view.notice == null && view.history?.retry == null && view.status != ChatStatus.Interrupting
            if (block.reasoning) ThinkingBlock(block.value, view.preferences.thinking, streaming = streaming && endsLive)
            else MessageMarkdown(block.value, streaming = streaming, copied = copied)
        }
        is MessageBlock.Reference -> if (block.attachment == null) {
            Text(block.label, style = CoderTheme.type.code, color = CoderTheme.colors.contentSecondary)
        } else AnswerAttachment(block.attachment, files.ifEmpty { listOf(block.attachment) })
        is MessageBlock.Tool -> {
            val calls = remember(group) { group.filterIsInstance<MessageBlock.Tool>() }
            ConversationTools(calls, transcript, tools, view, feed)
        }
    }
}

/** Copies [text], or says that it did not work, as with a text too large for the clipboard. */
internal fun Context.copyOrTell(label: String, text: String): Boolean = try {
    copySensitive(label, text)
    true
} catch (_: RuntimeException) {
    Toast.makeText(this, R.string.action_copy_failed, Toast.LENGTH_SHORT).show()
    false
}

@Composable
internal fun CopyButton(text: String, label: String) {
    val context = LocalContext.current
    IconButton(onClick = { context.copyOrTell(label, text) }) {
        Icon(painterResource(R.drawable.ic_copy_message), label, Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
    }
}
