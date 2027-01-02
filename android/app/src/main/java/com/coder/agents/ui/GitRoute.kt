package com.coder.agents.ui

import android.widget.Toast
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.pullRequest
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelTab
import com.coder.agents.conversation.editable
import com.coder.agents.git.*
import kotlinx.coroutines.CancellationException

@Composable
internal fun gitPanelContent(feed: ConversationFeed, view: ConversationView, chat: ChatSummary, panel: GitPanel,
    onOpenWorkspace: (String) -> Unit, place: PanelPlace, focus: () -> Unit): @Composable (Boolean) -> Unit {
    val git = feed.git
    // A tab this chat cannot show right now stays saved.
    val tab = if (panel.tab in feed.panelTabs(view)) panel.tab else PanelTab.Summary
    val workspace = view.record?.workspaceId.takeIf { view.workspaceConnected }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    if (workspace != null) LaunchedEffect(workspace, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { git.watch(workspace) }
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
        local != null -> Result.success(RemoteDiff(local.files))
        remote != null && tab == PanelTab.Git && !(waiting && panel.target != null) -> remoteFiles(git, remote, revision)
        else -> null
    }
    val files = result?.getOrNull()?.files
    val readsFiles = if (local == null || workspace == null || panel.path == null) false
        else key(git, workspace) { produceState(false) { value = git.readsFiles(workspace) }.value }
    val signIn = result?.getOrNull()?.signIn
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
                    if (path == null && signIn == null) Toast.makeText(context, R.string.git_no_diff, Toast.LENGTH_SHORT).show()
                }
            }
            selected != panel.selected || (panel.path != null && files != null && files.none { it.path == panel.path }) ->
                navigate(GitPanel(selected, tab = panel.tab))
        }
    }
    LaunchedEffect(panel.tab) { feed.panelTab = panel.tab }
    return { pane ->
        CompositionLocalProvider(LocalPanelPlace provides place.takeIf { pane }) {
            GitPanelView(views, selected, panel, result?.map { it.files }, waiting, editable, pane, view.composer.draft.comments, feed.diffStyle,
                tab = tab,
                tabs = { if (!pane || !place.full || tab != PanelTab.Preview) PanelTabBar(feed, view, pane, tab) {
                    place.select(it)
                    if (it == PanelTab.Preview) feed.previews?.run { active?.let { shown -> select(shown.id) } }
                    navigate(panel.copy(tab = it))
                } },
                content = when (tab) {
                    PanelTab.Git -> null
                    PanelTab.Summary -> ({
                        ChatOverviewTab(feed, view, chat, tree.takeIf { it.workspace == view.record?.workspaceId } ?: WorkingTree(), onOpenWorkspace,
                            place.takeIf { pane }) {
                            navigate(GitPanel(it))
                        }
                    })
                    PanelTab.Terminal -> ({ TerminalPanel(feed, view, pane) })
                    PanelTab.Preview -> ({ feed.previews?.let { PreviewPanel(it, view, pane) } })
                },
                onNavigate = ::navigate, onRefresh = ::refresh, onCommit = {
                    feed.edit { it.appendCommit(prompt) }
                    place.showField(pane) { navigate(null) }
                    focus()
                }, onAdd = { comment ->
                    feed.edit { it.addComment(comment) }
                    navigate(panel.copy(comment = null))
                    if (pane) {
                        place.showField(pane = true) {}
                        focus()
                    }
                }, onReview = {
                    navigate(null)
                    focus()
                }, onViewPr = { link ->
                    context.openWebLink(link.pullRequest)
                }, signIn = signIn?.let { auth -> { GitSignInCard(auth, view.record?.owned == true) { revision++ } } },
                readFile = if (local != null && readsFiles) ({ path -> git.workspaceText(local.root, path) }) else null,
                onBack = { if (!pane) navigate(panel.back()) else if (!place.back(panel.copy(tab = tab), ::navigate)) navigate(null) })
        }
    }
}

@Composable
private fun remoteFiles(git: GitFeed, remote: ChatDiff, revision: Int): Result<RemoteDiff>? =
    key(git, remote) {
        produceState<Result<RemoteDiff>?>(null, revision) {
            // The sign-in card stays while the diff loads again, so it can load once more after the next return.
            val signIn = value?.getOrNull()?.signIn
            if (signIn == null) value = null
            value = try {
                Result.success(git.remote(remote.ref))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (signIn != null) Result.success(RemoteDiff(emptyList(), signIn.copy(failed = true))) else Result.failure(e)
            }
        }.value
    }
