package com.coder.agents.ui

import android.widget.Toast
import androidx.compose.runtime.*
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
import com.coder.agents.conversation.PanelTab
import com.coder.agents.conversation.editable
import com.coder.agents.git.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun gitPanelContent(feed: ConversationFeed, view: ConversationView, chat: ChatSummary, panel: GitPanel,
    onExpired: () -> Unit, onOpenWorkspace: (String) -> Unit, focus: () -> Unit): @Composable (Boolean) -> Unit {
    val git = feed.git
    // A chat without a workspace has no terminal, and without the
    // experiment or a preview tab there is nothing to show, but the saved
    // tab stays saved.
    val tab = when {
        panel.tab == PanelTab.Terminal && !feed.showsTerminal(view) -> PanelTab.Summary
        panel.tab == PanelTab.Preview && !feed.showsPreviews(view) -> PanelTab.Summary
        else -> panel.tab
    }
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
        remote != null && tab == PanelTab.Git && !(waiting && panel.target != null) -> remoteFiles(git, remote, revision, onExpired)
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
                if (match != null) navigate(match)
                else if (result != null || selected == null) {
                    val path = files?.firstOrNull { it.path == panel.target.removePrefix("./") }?.path
                    navigate(GitPanel(selected, path))
                    if (path == null) Toast.makeText(context, R.string.git_no_diff, Toast.LENGTH_SHORT).show()
                }
            }
            selected != panel.selected || (panel.path != null && files != null && files.none { it.path == panel.path }) ->
                navigate(GitPanel(selected, tab = panel.tab))
        }
    }
    LaunchedEffect(panel.tab) { feed.panelTab = panel.tab }
    return { pane ->
        GitPanelView(views, selected, panel, result, waiting, editable, pane, view.composer.draft.comments,
            tab = tab,
            tabs = { PanelTabBar(feed, view, pane, tab, onExpired) { navigate(panel.copy(tab = it)) } },
            content = when (tab) {
                PanelTab.Git -> null
                PanelTab.Summary -> ({
                    ChatOverviewTab(feed, view, chat, if (workspace == null) WorkingTree() else tree, onExpired, onOpenWorkspace) {
                        navigate(GitPanel(it))
                    }
                })
                PanelTab.Terminal -> ({ TerminalPanel(feed, view, pane, onExpired) })
                PanelTab.Preview -> ({ PreviewPanel(feed, view, pane, onExpired) })
            },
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
