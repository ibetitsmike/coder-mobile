package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.Context
import android.widget.Toast
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CoroutineScope
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.*
import com.coder.agents.git.repoLabel
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.Submission
import com.coder.agents.conversation.canInterrupt
import com.coder.agents.conversation.working
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.Workspace
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import okhttp3.HttpUrl

// One lifecycle-bound load: it restarts when the screen returns.
internal suspend fun Lifecycle.repeatOnStart(load: suspend CoroutineScope.() -> Unit) {
    repeatOnLifecycle(Lifecycle.State.STARTED) { load() }
}

internal fun Context.openWebLink(url: HttpUrl?, onFailure: () -> Unit = {
    Toast.makeText(this, R.string.browser_required, Toast.LENGTH_SHORT).show()
}) {
    if (url == null) return
    if (url.host == com.coder.agents.demo.DemoServer.origin.host) {
        Toast.makeText(this, R.string.demo_unavailable, Toast.LENGTH_SHORT).show()
        return
    }
    try {
        CustomTabsIntent.Builder().build().launchUrl(this, url.toString().toUri())
    } catch (_: ActivityNotFoundException) {
        onFailure()
    }
}

internal data class ActionTarget(
    val id: String,
    val action: ChatAction? = null,
    val fromList: Boolean = false,
)

internal class ChatActionState(val source: ChatSource, retainedRename: MutableState<RenameDraft?>, val window: Any) {
    var rename by retainedRename
        private set
    private var transient by mutableStateOf<ActionTarget?>(null)
    val target get() = rename?.let { ActionTarget(it.id, ChatAction.Rename) } ?: transient
    val pending get() = source.writes.pending
    val snackbar = SnackbarHostState()
    // The list row that shows its swipe actions.
    var swiped by mutableStateOf<String?>(null)

    fun show(id: String, action: ChatAction? = null, fromList: Boolean = false) {
        if (id in pending) return
        dismiss()
        if (action == ChatAction.Rename) rename = RenameDraft(id)
        else transient = ActionTarget(id, action, fromList)
    }

    fun pinMoves(rows: List<ChatSummary>, id: String, query: ChatQuery): PinMoves =
        if (query.narrowsPins || source.writes.movingPins) PinMoves.none else rows.pinMoves(id, source.userId)

    fun dismiss() {
        rename = null
        transient = null
    }
}

@Composable
internal fun rememberChatActions(source: ChatSource): ChatActionState {
    val rename = retain(source) { mutableStateOf<RenameDraft?>(null) }
    val window = retain(source) { Any() }
    return remember(source) { ChatActionState(source, rename, window) }
}

/** Whether the user may share the chat. False while that is unknown. */
@Composable
internal fun rememberShares(source: ChatSource, chat: ChatSummary?, id: String? = chat?.id): Boolean {
    val online by source.online.collectAsState()
    var allowed by remember(id) { mutableStateOf(false) }
    var unknown by remember(id) { mutableStateOf(true) }
    LaunchedEffect(id, chat != null, online) {
        val summary = chat ?: return@LaunchedEffect
        // Only an answer that is still missing is asked for again.
        if (!unknown) return@LaunchedEffect
        if (!summary.canActAsOwner(source.userId) || summary.parentId != null) return@LaunchedEffect
        allowed = try {
            (summary.organizationId != null && source.shareAllowed(summary)).also { unknown = false }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            false
        }
    }
    return allowed
}

@Composable
internal fun ChatActionHost(
    state: ChatActionState,
    feed: ChatFeed,
    // The chats of the projects that are open.
    projectFeeds: List<ChatFeed>,
    pins: ProjectPins?,
    expansion: SubagentExpansion,
    conversation: ConversationFeed?,
    projects: List<ChatProject>?,
    projectError: Boolean,
    onRetry: () -> Unit,
    onOpenWorkspace: (String) -> Unit,
    // The open chat went away with its workspace. It may not be on screen.
    onLeave: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val resources = LocalResources.current
    val currentFeed by rememberUpdatedState(feed)
    val pages by rememberUpdatedState(projectFeeds)
    val active by rememberUpdatedState(conversation)
    val source = state.source
    val online by source.online.collectAsState()
    val openWindow = LocalOpenWindow.current
    val openWorkspace by rememberUpdatedState(onOpenWorkspace)
    val leave by rememberUpdatedState(onLeave)
    for ((id, write) in state.pending) key(write) {
        LaunchedEffect(write) {
            val failure = write.result.await()
            // Every window settles its own lists and dialog.
            source.writes.consume(id, write)
            val rename = state.rename?.takeIf { it.id == id }
            when (failure) {
                null -> {
                    currentFeed.committed(id, write.edit)
                    pages.forEach { it.committed(id, write.edit) }
                    if (write.edit is ChatEdit.Read) pins?.invalidate()
                    active?.takeIf { it.id == id }?.refresh()
                    if (rename != null) state.dismiss()
                    if (write.edit is ChatEdit.ArchiveAndDelete && write.window === state.window && active?.belongsTo(id) == true) leave()
                    val stalled = (write.edit as? ChatEdit.ArchiveAndDelete)?.workspace?.takeIf { write.stalled && write.window === state.window }
                    val project = (write.edit as? ChatEdit.Move)?.offer?.takeIf { write.window === state.window }
                    if (project != null && pins?.isPinned(project.id) == false) scope.launch {
                        val message = resources.getString(R.string.action_moved, project.name) + "\n" + resources.getString(R.string.action_moved_pin)
                        val chosen = state.snackbar.showSnackbar(message, resources.getString(R.string.projects_pin),
                            withDismissAction = true, duration = SnackbarDuration.Long)
                        if (chosen == SnackbarResult.ActionPerformed) try {
                            pins.pin(project)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            state.snackbar.showSnackbar(resources.getString(R.string.projects_pin_failed))
                        }
                    }
                    if (stalled != null) scope.launch {
                        state.snackbar.showSnackbar(resources.getString(R.string.action_archive_delete_stalled, stalled.name), duration = SnackbarDuration.Long)
                    }
                }
                is SessionExpired -> {}
                is WorkspaceDeleteFailure -> {
                    currentFeed.committed(id, write.edit)
                    pages.forEach { it.committed(id, write.edit) }
                    active?.takeIf { it.id == id }?.refresh()
                    val workspace = (write.edit as ChatEdit.ArchiveAndDelete).workspace
                    if (workspace != null && write.window === state.window) scope.launch {
                        val message = (failure.cause as? HttpFailure)?.apiMessage ?: resources.getString(R.string.ws_delete_failed, workspace.name)
                        val chosen = state.snackbar.showSnackbar(message + "\n" + resources.getString(R.string.action_archive_delete_kept),
                            resources.getString(R.string.action_archive_delete_open), withDismissAction = true, duration = SnackbarDuration.Long)
                        if (chosen == SnackbarResult.ActionPerformed) openWorkspace(workspace.id)
                    }
                }
                else -> {
                    currentFeed.refresh()
                    pages.forEach { it.refresh() }
                    val detail = (failure as? HttpFailure)?.apiMessage
                    val workspace = (write.edit as? ChatEdit.ArchiveAndDelete)?.workspace
                    val message = if (workspace == null) detail ?: resources.getString(write.edit.failure())
                        else listOfNotNull(resources.getString(R.string.action_archive_delete_archive_failed, workspace.name), detail).joinToString(" ")
                    if (rename != null) rename.error = message
                    else if (write.window === state.window) scope.launch { state.snackbar.showSnackbar(message) }
                }
            }
        }
    }
    val target = state.target ?: return
    val id = target.id
    // A page row can be a chat the main list has not loaded.
    val row = feed.rows?.chat(id) ?: pages.firstNotNullOfOrNull { it.rows?.chat(id) }
    val current = conversation?.takeIf { it.id == id }
    val view = current?.view?.collectAsState()?.value
    val action = target.action
    val startedOnline = retain(id, action) { online }
    // The active record is temporarily absent while its stream restarts after a resize.
    if (action == ChatAction.Rename && current != null && view?.record == null && view?.failure == null) return
    val chat = if (current == null) row else view?.actionSummary(row)?.takeIf { it.id == id }
    val expanded = if (target.fromList && feed.query.search.isBlank() && row != null) expansion.isExpanded(id) else null
    // Move up and Move down act on the pinned order from the list row only,
    // as the web reorders pins by drag in its sidebar (ChatMenuSurface.list).
    val moves = if (target.fromList) state.pinMoves(feed.rows.orEmpty(), id, feed.query) else PinMoves.none
    // Asked once per opening of the menu and hidden while unknown (docs/06
    // section 6.1). Keyed by the chat, not the target: choosing Share changes
    // the target and must keep the answer.
    val shareAllowed = rememberShares(source, chat, id)
    val options = chat?.actions(source.userId, current != null, expanded, target.fromList, shareAllowed,
        windows = openWindow != null)
        .orEmpty().withPinMoves(moves)
    if (chat == null || action != null && (action !in options || !chat.enabled(action, startedOnline))) {
        LaunchedEffect(target) {
            state.dismiss()
            if (!startedOnline && action != null && action in options && chat?.enabled(action) == true) scope.launch {
                state.snackbar.showSnackbar(resources.getString(R.string.offline_action))
            }
        }
        return
    }
    fun write(edit: ChatEdit) {
        if (edit !is ChatEdit.Rename) state.dismiss()
        state.rename?.error = null
        source.writes.submit(scope, id, edit, state.window)
    }
    val links = chat.diffs.filter { it.pullRequest != null }
    fun open(link: ChatDiff) {
        state.dismiss()
        context.openWebLink(link.pullRequest) {
            scope.launch { state.snackbar.showSnackbar(resources.getString(R.string.browser_required)) }
        }
    }
    when (action) {
        null -> {
            val project = projects?.find { it.id == chat.projectId }?.name
            var workspace by remember(chat.workspaceId) { mutableStateOf(view?.workspaceName) }
            LaunchedEffect(chat.workspaceId) {
                if (workspace != null || chat.workspaceId == null) return@LaunchedEffect
                try {
                    workspace = source.workspaceName(chat)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    workspace = null
                }
            }
            val status = if (!online && chat.status.working) stringResource(R.string.conversation_was_working)
                else shownChatStatus(chat.shownStatus) ?: chat.shownStatus.wire
            val subtitle = listOfNotNull(status, workspace, project).joinToString(" · ")
            val pr = pullRequestLabel(links)
            val stop = if (!target.fromList && view?.working == true && view.canInterrupt) ({
                state.dismiss()
                current.submit(Submission.Interrupt)
            }) else null
            ChatActions(chat, subtitle, project, pr, options, { state.show(id, it, target.fromList) }, state::dismiss, stop, online = online)
        }
        ChatAction.ShowSubagents, ChatAction.HideSubagents -> LaunchedEffect(target) {
            state.dismiss()
            expansion.toggle(id)
        }
        ChatAction.Rename -> key(id) {
            RenameChatDialog(chat.title, id in state.pending, requireNotNull(state.rename), { write(ChatEdit.Rename(it)) },
                { source.propose(id) }, state::dismiss)
        }
        ChatAction.Move -> MoveChatSheet(chat, projects, projectError, onRetry, state::dismiss) { project ->
            if (chat.projectId != project) {
                write(ChatEdit.Move(project, projects?.find { it.id == project && pins?.offersPin(chat, it.id) == true }))
            }
        }
        ChatAction.ViewPullRequest -> if (links.size == 1) {
            LaunchedEffect(target) { open(links.single()) }
        } else PullRequestSheet(links, state::dismiss, ::open)
        ChatAction.OpenWindow -> LaunchedEffect(target) {
            state.dismiss()
            openWindow?.invoke(HomeSection.Agents, id)
        }
        ChatAction.CopyBranch, ChatAction.CopyId -> LaunchedEffect(target) {
            state.dismiss()
            val message = context.copyChatValue(chat, action)
            scope.launch { state.snackbar.showSnackbar(resources.getString(message)) }
        }
        ChatAction.Share -> {
            // A fresh model every open keeps stale selections and errors out
            // (ChatSharingPopover.tsx:84-93).
            val model = remember(target) { ChatSharingModel(requireNotNull(chat), source) }
            // No optimistic update: the list refetches after a successful
            // change (docs/06 section 6.2).
            ChatSharingSheet(model, onDismiss = state::dismiss, notify = { message ->
                scope.launch { state.snackbar.showSnackbar(resources.getString(message)) }
            }, onChanged = {
                currentFeed.refresh()
                pages.forEach { it.refresh() }
            })
        }
        ChatAction.Pin, ChatAction.Unpin -> LaunchedEffect(target) { write(ChatEdit.Pin(action == ChatAction.Pin)) }
        ChatAction.MoveUp, ChatAction.MoveDown -> {
            val position = if (action == ChatAction.MoveUp) moves.up else moves.down
            if (position == null) LaunchedEffect(target) { state.dismiss() }
            else LaunchedEffect(target) { write(ChatEdit.Reorder(position)) }
        }
        ChatAction.MarkRead, ChatAction.MarkUnread -> LaunchedEffect(target) { write(ChatEdit.Read(action == ChatAction.MarkRead)) }
        ChatAction.Archive, ChatAction.Unarchive -> LaunchedEffect(target) { write(ChatEdit.Archive(action == ChatAction.Archive)) }
        ChatAction.ArchiveAndDelete -> {
            var workspace by remember(target) { mutableStateOf<Workspace?>(null) }
            LaunchedEffect(target) {
                try {
                    val plan = source.archivePlan(chat)
                    if (plan.confirm) workspace = plan.workspace else write(ChatEdit.ArchiveAndDelete(plan.workspace))
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    state.dismiss()
                    val message = (e as? HttpFailure)?.apiMessage ?: resources.getString(R.string.action_archive_delete_lookup_failed)
                    scope.launch { state.snackbar.showSnackbar(message) }
                }
            }
            workspace?.let { ArchiveAndDeleteDialog(it.displayName(source.userId), state::dismiss) { write(ChatEdit.ArchiveAndDelete(it)) } }
        }
    }
}

private fun ConversationFeed.belongsTo(root: String) = id == root || view.value.record?.summary?.costTreeId == root

internal fun Context.copyChatValue(chat: ChatSummary, action: ChatAction): Int = try {
    if (action == ChatAction.CopyId) {
        copySensitive(getString(R.string.action_copy_id), chat.id)
        R.string.action_id_copied
    } else {
        copySensitive(getString(R.string.action_copy_branch), requireNotNull(chat.headBranch))
        R.string.action_branch_copied
    }
} catch (_: SecurityException) {
    R.string.action_copy_failed
}

// The move rows sit right under the pin toggle, as the menu draws pin,
// move up and move down together (ChatActionsMenuContent).
private fun List<ChatAction>.withPinMoves(moves: PinMoves): List<ChatAction> {
    val added = buildList {
        if (moves.up != null) add(ChatAction.MoveUp)
        if (moves.down != null) add(ChatAction.MoveDown)
    }
    if (added.isEmpty()) return this
    val anchor = indexOfFirst { it == ChatAction.Pin || it == ChatAction.Unpin }
    if (anchor < 0) return this
    return take(anchor + 1) + added + drop(anchor + 1)
}

private fun ChatEdit.failure() = when (this) {
    is ChatEdit.Pin -> if (pinned) R.string.action_pin_failed else R.string.action_unpin_failed
    is ChatEdit.Read -> if (read) R.string.action_read_failed else R.string.action_unread_failed
    is ChatEdit.Move -> R.string.action_move_failed
    is ChatEdit.ArchiveAndDelete -> R.string.action_archive_failed
    is ChatEdit.Archive -> if (archived) R.string.action_archive_failed else R.string.action_unarchive_failed
    is ChatEdit.Reorder -> R.string.action_reorder_failed
    is ChatEdit.Rename -> R.string.rename_chat_failed
}

@Composable
private fun MoveChatSheet(chat: ChatSummary, projects: List<ChatProject>?, failed: Boolean, retry: () -> Unit,
    dismiss: () -> Unit, choose: (String?) -> Unit) {
    val title = stringResource(R.string.action_move)
    AgentSheet(onDismissRequest = dismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        val choices = chat.projectChoices(projects.orEmpty())
        Text(title, Modifier.padding(horizontal = 24.dp).semantics { heading() }, style = CoderTheme.type.heading)
        LazyColumn(Modifier.fillMaxWidth().selectableGroup().padding(vertical = 8.dp)) {
            when {
                failed -> item {
                    Text(stringResource(R.string.action_projects_failed), Modifier.padding(horizontal = 24.dp))
                    TextButton(onClick = retry, Modifier.padding(horizontal = 16.dp)) { Text(stringResource(R.string.chat_retry)) }
                }
                projects == null -> item { Text(stringResource(R.string.action_loading_projects), Modifier.padding(horizontal = 24.dp)) }
                choices.isEmpty() -> item { Text(stringResource(R.string.action_no_projects), Modifier.padding(horizontal = 24.dp)) }
                else -> items(choices, key = { it.id }) { project ->
                    ProjectSheetRow(project, project.id == chat.projectId) { choose(project.id) }
                }
            }
            if (chat.projectId != null) item {
                TextButton(onClick = { choose(null) }, Modifier.padding(horizontal = 16.dp)) { Text(stringResource(R.string.action_remove_project)) }
            }
        }
    }
}

/** The number of one pull request, or how many there are. */
@Composable
internal fun pullRequestLabel(links: List<ChatDiff>): String? =
    if (links.size > 1) pluralStringResource(R.plurals.action_prs, links.size, links.size)
    else links.singleOrNull()?.pullNumber?.let { stringResource(R.string.action_pull_number, it) }

@Composable
private fun PullRequestSheet(links: List<ChatDiff>, dismiss: () -> Unit, open: (ChatDiff) -> Unit) {
    val title = stringResource(R.string.action_view_pull_request)
    AgentSheet(onDismissRequest = dismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        val multiple = links.map { it.ref.origin }.distinct().size > 1
        LazyColumn {
            items(links) { link ->
                val repo = if (multiple) repoLabel(link.ref.origin)?.substringAfterLast('/') else null
                val label = link.pullNumber?.let { stringResource(R.string.action_pull_number, it) } ?: stringResource(R.string.action_pull_request)
                TextButton(onClick = { open(link) }, Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
                    Text(listOfNotNull(repo, label, link.title).joinToString(" · "))
                }
            }
        }
    }
}
