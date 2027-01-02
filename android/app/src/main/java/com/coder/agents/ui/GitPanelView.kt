package com.coder.agents.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.pullNumber
import com.coder.agents.chats.pullRequest
import com.coder.agents.conversation.LineComment
import com.coder.agents.conversation.PanelTab
import com.coder.agents.git.*
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.abs

@Composable
internal fun GitPanelView(
    views: GitViews,
    selected: GitView?,
    panel: GitPanel,
    result: Result<List<DiffFile>>?,
    waiting: Boolean,
    editable: Boolean,
    pane: Boolean,
    pending: List<LineComment>,
    style: DiffStyle,
    tab: PanelTab,
    tabs: @Composable () -> Unit,
    // Replaces the file list while another tab is selected.
    content: (@Composable () -> Unit)? = null,
    onNavigate: (GitPanel?) -> Unit,
    onRefresh: () -> Unit,
    onCommit: () -> Unit,
    onAdd: (LineComment) -> Unit,
    onViewPr: (ChatDiff) -> Unit,
    // Closes the panel for the comments in the composer.
    onReview: () -> Unit,
    // Takes the place of the diff until the owner signs in to the Git provider.
    signIn: (@Composable () -> Unit)? = null,
    // Null where the diff cannot show more of its files.
    readFile: (suspend (String) -> WorkspaceText)? = null,
    onBack: () -> Unit = { onNavigate(panel.back()) },
) {
    val colors = CoderTheme.colors
    val title = stringResource(when (tab) {
        PanelTab.Summary -> R.string.overview_title
        PanelTab.Git -> R.string.git_title
        PanelTab.Terminal -> R.string.panel_terminal
        PanelTab.Preview -> R.string.panel_preview
    })
    val list = key(selected) { rememberLazyListState() }
    val files = result?.getOrNull()
    // In a pane the tabs stay above a file, so another one can cover it.
    val file = if (content != null) null else files?.firstOrNull { it.path == panel.path && selected == panel.selected }
    val back = onBack
    fun select(view: GitView) { if (view != selected) onNavigate(GitPanel(view)) }
    val commit = selected is GitView.Working && editable
    val enabled = !waiting && !files.isNullOrEmpty()
    val namedPane = Modifier.semantics { paneTitle = title }
    val height = if (pane) 1f else 0.86f
    @Composable
    fun fileList(modifier: Modifier, scroll: LazyListState) {
        BoxWithConstraints(modifier.fillMaxWidth().fillMaxHeight(height)) {
            val compact = maxHeight < 480.dp
            if (pane) WideGitList(views, selected, result, waiting, ::select, { onNavigate(GitPanel(selected, it)) }, onRefresh, onViewPr, signIn, scroll) {
                if (commit) CommitFooter(enabled, onCommit, outline = true)
            } else Column {
                GitFileList(views, selected, result, waiting, editable, ::select, { onNavigate(GitPanel(selected, it)) },
                    onRefresh, if (compact) onCommit else null, onViewPr, signIn, scroll, Modifier.weight(1f))
                if (!compact && commit) CommitFooter(enabled, onCommit)
            }
        }
    }
    // The full-screen dialog reveals the existing sheet. A pane previews its own list.
    if (!pane) AgentSheet(onDismissRequest = { onNavigate(null) }, modifier = namedPane) {
        tabs()
        if (content != null) Box(Modifier.fillMaxHeight(height)) { content() } else fileList(Modifier, list)
    } else if (file == null) {
        val progress = rememberBackProgress(selected, back)
        Column(namedPane.fillMaxSize().graphicsLayer {
            // Limit uniform shrink to the Material drawer distances until the pane swap commits.
            val swipe = progress.floatValue
            if (swipe != 0f && !size.isEmpty()) {
                val scale = 1f - abs(swipe) * minOf(24.dp.toPx() / size.width, 48.dp.toPx() / size.height)
                scaleX = scale
                scaleY = scale
                transformOrigin = TransformOrigin(if (swipe > 0f) 1f else 0f, 0.5f)
            }
        }) {
            tabs()
            if (content != null) Box(Modifier.fillMaxHeight(height)) { content() } else fileList(Modifier, list)
        }
    }
    if (file != null && files != null) {
        val repo = views.local(selected)
        val tracked = repo?.let(views::tracked) ?: views.remote(selected)
        val short = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() } < 480.dp
        key(selected) {
            GitFileView(file, panel.comment, pending, style, editable, pane, readFile?.takeIf { file.expandable },
                onChange = { onNavigate(panel.copy(comment = it)) }, onAdd = onAdd, onBack = back,
                onNext = files.next(file.path)?.let { { onNavigate(panel.copy(path = it)) } }, onReview = onReview,
                previewList = {
                    Column {
                        tabs()
                        fileList(Modifier, list.previewCopy())
                    }
                },
                heading = {
                    if (pane) {
                        tabs()
                        WideGitHead(views, selected, waiting, onRefresh)
                        HorizontalDivider(color = colors.borderDefault)
                    } else Text(title, style = CoderTheme.type.listTitle,
                        modifier = Modifier.padding(start = 16.dp, top = 12.dp, bottom = 12.dp).semantics { heading() })
                    if (!pane) HorizontalDivider(color = colors.borderDefault)
                    // The diff needs the height. The list of files has the same row.
                    if (!pane && !short) {
                        GitMetadataRow(Modifier.fillMaxWidth()) {
                            GitChips(views, selected, ::select)
                            if (tracked != null) PullRequestLink(tracked) { onViewPr(tracked) }
                        }
                        HorizontalDivider(color = colors.borderDefault)
                    }
                },
                footer = { if (commit) CommitFooter(enabled, onCommit, outline = true) })
        }
    }
}

@Composable
private fun GitFileList(views: GitViews, selected: GitView?, result: Result<List<DiffFile>>?, waiting: Boolean,
    editable: Boolean, onSelect: (GitView) -> Unit, onFile: (String) -> Unit, onRefresh: () -> Unit,
    inlineCommit: (() -> Unit)?, onViewPr: (ChatDiff) -> Unit, signIn: (@Composable () -> Unit)?, list: LazyListState, modifier: Modifier) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val repo = views.local(selected)
    val tracked = repo?.let(views::tracked) ?: views.remote(selected)
    val files = result?.getOrNull().orEmpty()
    val number = tracked?.pullNumber
    val heading = when {
        repo != null -> stringResource(R.string.git_working)
        number != null -> stringResource(R.string.git_pr, number)
        else -> stringResource(R.string.git_branch)
    }
    LazyColumn(modifier.fillMaxWidth(), state = list) {
        item {
            GitBranch(repo, tracked, waiting, onRefresh)
            if (waiting && !views.working.connected && views.working.everDirty.isNotEmpty()) {
                Text(stringResource(R.string.git_offline), Modifier.padding(horizontal = 16.dp),
                    color = colors.contentSecondary, style = type.bodySmall)
            }
            GitChips(views, selected, onSelect)
        }
        if (number != null) item {
            PullRequestRow(tracked, number, repo?.files?.size ?: 0) { onViewPr(tracked) }
        }
        if (selected != null) item {
            GitMetadataRow(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 20.dp, bottom = 8.dp)) {
                Text(heading, style = type.label, color = colors.contentSecondary, modifier = Modifier.padding(end = 8.dp))
                val added = files.sumOf { it.additions }
                val deleted = files.sumOf { it.deletions }
                if (added != 0 || deleted != 0) LineCounts(added, deleted)
            }
        }
        if (signIn != null) item { signIn() } else if (files.isEmpty() && selected != null) item { NoFiles(result, repo != null, onRefresh) }
        items(files, key = { it.path }) { file ->
            val top = if (file === files.first()) 8.dp else 0.dp
            val bottom = if (file === files.last()) 8.dp else 0.dp
            val shape = RoundedCornerShape(top, top, bottom, bottom)
            GitFileRow(file.path, file.status, file.additions, file.deletions, onOpen = { onFile(file.path) },
                modifier = Modifier.padding(horizontal = 16.dp).clip(shape).border(1.dp, colors.borderSecondary, shape))
        }
        if (repo != null && editable && inlineCommit != null) item { CommitFooter(!waiting && files.isNotEmpty(), inlineCommit) }
    }
}

/** Why there are no files to list. */
@Composable
internal fun NoFiles(result: Result<List<DiffFile>>?, local: Boolean, onRefresh: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        val message = when {
            result == null -> R.string.git_loading
            result.isFailure -> R.string.git_refresh_failed
            local -> R.string.git_empty
            else -> R.string.git_no_pushed
        }
        Text(stringResource(message), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
        if (result?.isFailure == true) TextButton(onClick = onRefresh) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun GitBranch(repo: LocalRepository?, tracked: ChatDiff?, waiting: Boolean, onRefresh: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val branch = repo?.let { it.branch.ifBlank { it.name } } ?: tracked?.headBranch ?: tracked?.ref?.branch?.ifBlank { null }
    val label = (repo?.origin ?: tracked?.ref?.origin)?.let(::repoLabel) ?: repo?.name
    val commits = tracked?.commits
    val base = tracked?.baseBranch
    val ahead = if (commits != null && base != null) pluralStringResource(R.plurals.git_ahead, commits, commits, base) else null
    Row(Modifier.padding(start = 20.dp, end = 8.dp, top = 12.dp, bottom = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(R.drawable.ic_action_copy_branch), null, tint = colors.contentSecondary)
        val context = LocalContext.current
        val copy = stringResource(R.string.action_copy_branch)
        val actions = branch?.let { listOf(RowAction(copy, R.drawable.ic_action_copy_branch) { context.copySensitive(copy, it) }) }.orEmpty()
        val menu = remember { mutableStateOf(false) }
        Column(Modifier.weight(1f).then(if (actions.isEmpty()) Modifier else Modifier.holdFor(actions, menu)),
            verticalArrangement = Arrangement.spacedBy(2.dp)) {
            val name = branch ?: if (tracked != null) stringResource(R.string.git_branch)
                else stringResource(if (waiting) R.string.git_waiting else R.string.git_unavailable)
            Text(name, style = type.code, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val details = listOfNotNull(label, ahead).joinToString(" · ")
            if (details.isNotEmpty()) Text(details, style = type.mono,
                color = colors.contentSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
            RowActionMenu(actions, menu)
        }
        IconButton(onClick = onRefresh) { Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.git_refresh)) }
    }
}

@Composable
private fun GitChips(views: GitViews, selected: GitView?, onSelect: (GitView) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()).selectableGroup().padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((id, label) in views.labels()) key(id) { AgentChip(label, selected == id, onClick = { onSelect(id) }) }
    }
}

/** Everything the Git tab can show, with the names that tell them apart. */
@Composable
internal fun GitViews.labels(): List<Pair<GitView, String>> {
    val repos = working.repositories
    val origins = remotes.keys.map { it.origin }.distinct()
    val branches = remotes.values.count { it.pullNumber == null }
    return repos.values.map { repo ->
        val name = if (repos.size > 1) repo.name else null
        GitView.Working(repo.root) to listOfNotNull(stringResource(R.string.working), name, repo.files.size).joinToString(" · ")
    } + remotes.values.sortedBy { it.pullNumber != null }.map { remote ->
        val name = if (origins.size > 1) repoLabel(remote.ref.origin) else null
        val label = remote.pullNumber?.let { stringResource(R.string.git_pr, it) } ?: listOfNotNull(
            stringResource(R.string.git_branch), remote.ref.branch.takeIf { branches > 1 }, remote.files).joinToString(" · ")
        GitView.Remote(remote.ref) to listOfNotNull(name, label).joinToString(" · ")
    }
}

@Composable
internal fun GitMetadataRow(modifier: Modifier, content: @Composable FlowRowScope.() -> Unit) {
    FlowRow(modifier, horizontalArrangement = Arrangement.SpaceBetween,
        itemVerticalAlignment = Alignment.CenterVertically, content = content)
}

@Composable
private fun PullRequestRow(tracked: ChatDiff, number: String, working: Int, onViewPr: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    GitMetadataRow(Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp).fillMaxWidth()
        .border(1.dp, colors.borderSecondary, RoundedCornerShape(8.dp)).heightIn(min = 64.dp)
        .padding(horizontal = 16.dp, vertical = 10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_pull_request), null, tint = colors.contentSecondary)
            Column(Modifier.weight(1f, fill = false)) {
                Text(stringResource(if (tracked.draft) R.string.git_draft_pr else R.string.git_pull_request, number), style = type.listTitle)
                val detail = if (working > 0) pluralStringResource(R.plurals.git_unpushed, working, working) else tracked.title
                if (detail != null) Text(detail, style = type.listSupporting, color = colors.contentSecondary,
                    maxLines = if (working > 0) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
            }
        }
        PullRequestLink(tracked, onViewPr)
    }
}

@Composable
private fun PullRequestLink(tracked: ChatDiff, onViewPr: () -> Unit) {
    val actions = pullRequestActions(tracked.pullRequest ?: return)
    val menu = remember { mutableStateOf(false) }
    Box(Modifier.clip(RoundedCornerShape(8.dp)).holdFor(actions, menu, onViewPr).heightIn(min = 48.dp).padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center) {
        Text(stringResource(R.string.git_view_pr), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentLink)
        RowActionMenu(actions, menu)
    }
}

@Composable
private fun CommitFooter(enabled: Boolean, onCommit: () -> Unit, outline: Boolean = false) {
    val type = CoderTheme.type
    val colors = CoderTheme.colors
    HorizontalDivider(color = colors.borderDefault)
    Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Button(onClick = onCommit, enabled = enabled, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
            shape = RoundedCornerShape(8.dp),
            colors = if (outline) ButtonDefaults.outlinedButtonColors(contentColor = colors.contentPrimary) else ButtonDefaults.buttonColors(),
            border = if (outline) ButtonDefaults.outlinedButtonBorder(enabled) else null) {
            Icon(painterResource(R.drawable.ic_git_commit), null, Modifier.size(20.dp))
            Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.git_commit), style = type.button)
        }
        if (!outline) Text(stringResource(R.string.git_explain, stringResource(R.string.git_prompt)), style = type.caption,
            color = colors.contentSecondary, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
    }
}
