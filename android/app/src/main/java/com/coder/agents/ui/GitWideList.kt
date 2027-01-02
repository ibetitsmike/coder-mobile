package com.coder.agents.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatDiff
import com.coder.agents.chats.pullNumber
import com.coder.agents.chats.pullRepository
import com.coder.agents.chats.pullRequest
import com.coder.agents.files.fileNameText
import com.coder.agents.git.*
import com.coder.agents.ui.theme.CoderTheme

/** The repository of what shows, with the panel's buttons. */
@Composable
internal fun WideGitHead(views: GitViews, selected: GitView?, waiting: Boolean, onRefresh: () -> Unit) {
    val repo = views.local(selected)
    val tracked = repo?.let(views::tracked) ?: views.remote(selected)
    val name = (repo?.origin ?: tracked?.ref?.origin)?.let(::repoLabel) ?: repo?.name ?: tracked?.pullRepository
        ?: stringResource(if (selected != null) R.string.git_title else if (waiting) R.string.git_waiting else R.string.git_unavailable)
    val place = LocalPanelPlace.current
    PanelHead(name, R.drawable.ic_repository) {
        if (place != null) FullSizeButton(place)
        RoundButton(R.drawable.ic_git_refresh, stringResource(R.string.git_refresh), onClick = onRefresh)
    }
}

/** The Git tab of a wide window: the repository, what of it shows, and the files. */
@Composable
internal fun WideGitList(views: GitViews, selected: GitView?, result: Result<List<DiffFile>>?, waiting: Boolean,
    onSelect: (GitView) -> Unit, onFile: (String) -> Unit, onRefresh: () -> Unit, onViewPr: (ChatDiff) -> Unit,
    signIn: (@Composable () -> Unit)?, list: LazyListState, footer: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val repo = views.local(selected)
    val tracked = repo?.let(views::tracked) ?: views.remote(selected)
    val files = result?.getOrNull().orEmpty()
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val low = maxHeight < 480.dp
        Column {
            WideGitHead(views, selected, waiting, onRefresh)
            LazyColumn(Modifier.fillMaxWidth().weight(1f), state = list, contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
                item {
                    if (waiting && !views.working.connected && views.working.everDirty.isNotEmpty()) {
                        Text(stringResource(R.string.git_offline), Modifier.padding(bottom = 8.dp), color = colors.contentSecondary, style = type.bodySmall)
                    }
                    if (selected != null) {
                        ViewChoice(views, selected, files, onSelect)
                        ViewDetails(repo, tracked, onViewPr)
                    }
                }
                if (signIn != null) item { signIn() }
                else if (files.isEmpty() && selected != null) item { NoFiles(result, repo != null, onRefresh) }
                else if (files.isNotEmpty()) item {
                    Text(pluralStringResource(R.plurals.git_files_changed, files.size, files.size),
                        Modifier.padding(top = 16.dp, bottom = 10.dp).semantics { heading() }, style = type.label, color = colors.contentSecondary)
                }
                items(files, key = { it.path }) { file ->
                    Column(Modifier.listCard(file === files.first(), file === files.last(), 14.dp, filled = false)) {
                        if (file !== files.first()) HorizontalDivider(color = colors.borderDefault)
                        WideFileRow(file) { onFile(file.path) }
                    }
                }
                if (low) item { footer() }
            }
            if (!low) footer()
        }
    }
}

@Composable
private fun ViewChoice(views: GitViews, selected: GitView, files: List<DiffFile>, onSelect: (GitView) -> Unit) {
    val colors = CoderTheme.colors
    val labels = views.labels()
    val remote = views.remote(selected)
    val name = labels.firstOrNull { it.first == selected }?.second.orEmpty()
    val added = if (files.isEmpty() && remote != null) remote.additions else files.sumOf { it.additions }
    val deleted = if (files.isEmpty() && remote != null) remote.deletions else files.sumOf { it.deletions }
    val choose = stringResource(R.string.panel_choose_view)
    var open by remember { mutableStateOf(false) }
    PanelCard {
        Box {
            Row(Modifier.fillMaxWidth().then(if (labels.size < 2) Modifier else Modifier.clickable(role = Role.DropdownList, onClickLabel = choose) { open = true })
                .heightIn(min = 48.dp).padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(painterResource(if (remote?.pullNumber != null) R.drawable.ic_pull_request else R.drawable.ic_action_copy_branch), null,
                    Modifier.size(18.dp), tint = colors.contentSecondary)
                FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(10.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                    Text(name, style = CoderTheme.type.listTitle)
                    if (added != 0 || deleted != 0) LineCounts(added, deleted)
                }
                if (labels.size > 1) Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                    Modifier.size(16.dp).graphicsLayer { rotationZ = 90f }, tint = colors.contentSecondary)
            }
            DropdownMenu(expanded = open, onDismissRequest = { open = false }, containerColor = colors.surfaceRaised) {
                for ((view, label) in labels) DropdownMenuItem(text = { Text(label, style = CoderTheme.type.body) },
                    modifier = Modifier.semantics { this.selected = view == selected },
                    trailingIcon = { if (view == selected) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp)) },
                    onClick = {
                        open = false
                        onSelect(view)
                    })
            }
        }
    }
}

/** The pull request or the branch of what shows. */
@Composable
private fun ViewDetails(repo: LocalRepository?, tracked: ChatDiff?, onViewPr: (ChatDiff) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val context = LocalContext.current
    val branch = repo?.let { it.branch.ifBlank { it.name } } ?: tracked?.headBranch ?: tracked?.ref?.branch?.ifBlank { null }
    val copy = stringResource(R.string.action_copy_branch)
    val copyBranch = branch?.let { listOf(RowAction(copy, R.drawable.ic_action_copy_branch) { context.copySensitive(copy, it) }) }.orEmpty()
    Column(Modifier.fillMaxWidth().padding(top = 12.dp)) {
        if (tracked?.pullNumber != null) {
            val title = listOfNotNull(stringResource(R.string.overview_branch_draft).takeIf { tracked.draft }, tracked.title).joinToString(" · ")
            if (title.isNotEmpty()) Text(title, style = type.bodySmall, color = colors.contentSecondary)
            val unpushed = repo?.files?.size ?: 0
            if (unpushed > 0) Text(pluralStringResource(R.plurals.git_unpushed, unpushed, unpushed), style = type.bodySmall, color = colors.contentSecondary)
            tracked.pullRequest?.let { link ->
                val menu = remember { mutableStateOf(false) }
                val actions = pullRequestActions(link) + copyBranch
                Box(Modifier.holdFor(actions, menu) { onViewPr(tracked) }.heightIn(min = 48.dp), contentAlignment = Alignment.CenterStart) {
                    Text(stringResource(R.string.git_view_pr), style = type.bodySmall, color = colors.contentLink)
                    RowActionMenu(actions, menu)
                }
            }
        } else if (branch != null) {
            val menu = remember { mutableStateOf(false) }
            val commits = tracked?.commits
            val base = tracked?.baseBranch
            Box {
                Column(Modifier.fillMaxWidth().holdFor(copyBranch, menu).heightIn(min = 48.dp), verticalArrangement = Arrangement.Center) {
                    Text(branch, style = type.code, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (commits != null && base != null) Text(pluralStringResource(R.plurals.git_ahead, commits, commits, base), style = type.mono,
                        color = colors.contentSecondary)
                }
                RowActionMenu(copyBranch, menu)
            }
        }
    }
}

@Composable
private fun WideFileRow(file: DiffFile, onOpen: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val path = fileNameText(file.path)
    val folder = path.substringBeforeLast('/', "")
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onOpen).heightIn(min = 64.dp).padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        StatusBadge(file.status)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(path.substringAfterLast('/'), style = type.code.copy(fontWeight = FontWeight.SemiBold), maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (folder.isNotEmpty()) Text("$folder/", style = type.mono, color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (file.additions != 0 || file.deletions != 0) LineCounts(file.additions, file.deletions)
        }
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp), tint = colors.contentSecondary)
    }
}
