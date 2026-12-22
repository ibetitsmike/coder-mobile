package com.coder.agents.ui

import android.widget.Toast
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.pullRequest
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.editable
import com.coder.agents.conversation.loadedAttachments
import com.coder.agents.git.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun gitPanelContent(feed: ConversationFeed, view: ConversationView, chat: ChatSummary, panel: GitPanel,
    onExpired: () -> Unit, onOpenWorkspace: (String) -> Unit, focus: () -> Unit): @Composable (Boolean) -> Unit {
    val git = feed.git
    val workspace = view.record?.workspaceId.takeIf { view.workspaceConnected }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    if (workspace != null) LaunchedEffect(workspace, lifecycle) {
        try {
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { git.watch(workspace) }
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    val tree by git.working.collectAsState()
    val views = remember(chat.diffs, chat.primary, tree, workspace) {
        GitViews(chat, if (workspace == null) WorkingTree() else tree)
    }
    val waiting = (view.record?.workspaceId != null && view.workspace == null) || (workspace != null && !tree.received)
    val match = remember(views.working, panel.target) { panel.target?.let(views.working::findFile) }
    val selected = when {
        waiting && panel.selected is GitView.Working -> panel.selected
        match != null -> match.selected
        else -> views.resolve(panel.selected)
    }
    val local = views.local(selected)
    val remote = views.remote(selected)
    var revision by remember { mutableIntStateOf(0) }
    val result = when {
        local != null -> Result.success(local.files)
        remote != null && !(waiting && panel.target != null) -> remoteFiles(git, remote, revision, onExpired)
        else -> null
    }
    val files = result?.getOrNull()
    val context = LocalContext.current
    fun navigate(next: GitPanel?) { git.panel.value = next }
    fun refresh() {
        feed.refresh()
        revision++
        if (workspace != null && !git.refresh()) Toast.makeText(context, R.string.git_refresh_failed, Toast.LENGTH_SHORT).show()
    }
    val editable = view.editable && view.composer.pending == null && view.composer.editing == null
    val prompt = stringResource(R.string.git_prompt)
    LaunchedEffect(panel.target, panel.selected, selected, tree, waiting, result) {
        when {
            waiting && (panel.target != null || panel.selected is GitView.Working) -> Unit
            panel.target != null -> {
                // A target is a git request, so it lands on the git tab.
                if (match != null) navigate(match.copy(overview = false))
                else if (result != null || selected == null) {
                    val path = files?.firstOrNull { it.path == panel.target.removePrefix("./") }?.path
                    navigate(GitPanel(selected, path, overview = false))
                    if (path == null) Toast.makeText(context, R.string.git_no_diff, Toast.LENGTH_SHORT).show()
                }
            }
            selected != panel.selected || (panel.path != null && files != null && files.none { it.path == panel.path }) ->
                navigate(panel.copy(selected = selected, path = null, target = null, comment = null))
        }
    }
    val working = if (workspace == null) WorkingTree() else tree
    val openGit = { selectedView: GitView -> navigate(GitPanel(selectedView, overview = false)) }
    return { pane ->
        if (panel.overview) {
            val tabs: @Composable () -> Unit = {
                PanelTabs(pane, overview = true, onOverview = {}, onGit = { navigate(panel.copy(overview = false)) })
            }
            val content: @Composable () -> Unit = {
                ChatOverviewPane(feed, view, chat, working, openGit, onOpenWorkspace, onExpired)
            }
            if (pane) {
                Column(Modifier.fillMaxSize()) {
                    tabs()
                    Box(Modifier.weight(1f)) { content() }
                }
            } else {
                AgentSheet(onDismissRequest = { navigate(null) }) {
                    tabs()
                    content()
                }
            }
        } else {
            val header: @Composable () -> Unit = {
                PanelTabs(pane, overview = false, onOverview = { navigate(panel.copy(overview = true)) }, onGit = {})
            }
            GitPanelView(views, selected, panel, result, waiting, editable, pane, view.composer.draft.comments,
                header = header,
                onNavigate = ::navigate, onRefresh = ::refresh, onCommit = {
                    feed.edit { it.appendCommit(prompt) }
                    navigate(null)
                    focus()
                }, onAdd = { comment ->
                    feed.edit { it.addComment(comment) }
                    navigate(if (pane) panel.copy(comment = null) else null)
                    focus()
                }, onViewPr = { link ->
                    context.openWebLink(link.pullRequest)
                })
        }
    }
}

// The overview tab's reads (ChatSummaryPanel gates them on visibility):
// earlier attachments for the oldest loaded message and the chat cost, keyed
// by the chat's cost tree root.
@Composable
private fun ChatOverviewPane(feed: ConversationFeed, view: ConversationView, chat: ChatSummary, working: WorkingTree,
    onOpenGit: (GitView) -> Unit, onOpenWorkspace: (String) -> Unit, onExpired: () -> Unit) {
    val history = view.history
    val oldest = history?.messages?.firstOrNull()?.id
    LaunchedEffect(history?.hasMore, oldest) {
        try {
            feed.overviewAttachments.load(oldest, history?.hasMore ?: false)
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    LaunchedEffect(chat.costTreeId) {
        try {
            feed.overviewCost.load(chat.costTreeId.ifEmpty { null })
        } catch (_: SessionExpired) {
            onExpired()
        }
    }
    val state = feed.overviewAttachments
    val attachments = loadedAttachments(view.history?.messages.orEmpty()) + state.rows.orEmpty()
    val complete = !(history?.hasMore ?: false) || (!state.failed && !state.loading && state.rows != null)
    val scope = rememberCoroutineScope()
    val openChat = LocalOpenChat.current
    val openAttachment = rememberAttachmentOpener()
    val overview = remember(chat, working, history?.subagentStatus) {
        ChatOverview(chat, working, history?.subagentStatus ?: emptyMap())
    }
    ChatOverviewView(
        overview = overview,
        chat = chat,
        workspace = view.workspace,
        agent = view.workspace?.agents[view.record?.agent],
        workspaceFailed = view.workspaceFailed && view.record?.workspaceId != null,
        cost = overviewCostState(feed.overviewCost),
        attachments = attachments,
        attachmentsComplete = complete,
        attachmentsFailed = state.failed,
        attachmentsLoading = state.loading,
        onRetryAttachments = {
            scope.launch {
                try {
                    feed.overviewAttachments.retry()
                } catch (_: SessionExpired) {
                    onExpired()
                }
            }
        },
        onOpenGit = onOpenGit,
        onOpenChat = openChat?.let { open ->
            { id ->
                feed.git.panel.value = null
                open(id)
            }
        },
        onOpenWorkspace = view.record?.workspaceId?.takeIf { view.workspaceConnected }?.let { id ->
            {
                feed.git.panel.value = null
                onOpenWorkspace(id)
            }
        },
        onOpenAttachment = openAttachment,
    )
}

@Composable
private fun remoteFiles(git: GitFeed, remote: ChatDiff, revision: Int, onExpired: () -> Unit): Result<List<DiffFile>>? =
    key(git, remote, revision) {
        produceState<Result<List<DiffFile>>?>(null) {
            value = try {
                val diff = git.remote(remote.ref)
                Result.success(withContext(Dispatchers.Default) { parseUnifiedDiff(diff) })
            } catch (e: CancellationException) {
                throw e
            } catch (e: SessionExpired) {
                onExpired()
                return@produceState
            } catch (e: Exception) {
                Result.failure(e)
            }
        }.value
    }
