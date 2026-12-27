package com.coder.agents.ui

import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleStartEffect
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.files.FileEntry
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileKind
import com.coder.agents.files.FilesHost
import com.coder.agents.files.FilesUnavailable
import com.coder.agents.files.Listing
import com.coder.agents.files.child
import com.coder.agents.files.parent
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import okio.ByteString

internal data class FilesMessage(
    val resource: Int = R.string.chat_load_failed,
    val text: String? = null,
    val tool: String? = null,
)

internal fun filesMessage(failure: Exception): FilesMessage = when (failure) {
    is FilesUnavailable -> {
        val tool = failure.tool?.takeIf { it.isNotEmpty() }
        FilesMessage(
            resource = if (tool == null) R.string.files_unavailable_shell else R.string.files_unavailable_tool,
            tool = tool,
        )
    }
    is FileFailure -> when (failure.end) {
        FileEnd.Gone -> FilesMessage(R.string.files_folder_gone)
        FileEnd.Denied -> FilesMessage(R.string.files_folder_denied)
        else -> FilesMessage(text = failure.detail.takeIf { it.isNotEmpty() })
    }
    is HttpFailure -> FilesMessage(
        resource = if (failure.apiMessage.isNullOrEmpty()) R.string.files_unreachable else R.string.chat_load_failed,
        text = failure.apiMessage?.takeIf { it.isNotEmpty() },
    )
    is IOException -> FilesMessage(R.string.files_unreachable)
    else -> FilesMessage()
}

internal fun fileNameText(text: String): String = buildString(text.length) {
    for (char in text) append(if (char.isISOControl() || char == '\u2028' || char == '\u2029' ||
        char in '\u202a'..'\u202e' || char in '\u2066'..'\u2069') '�' else char)
}

internal fun filesEntryClickable(entry: FileEntry): Boolean = entry.kind != FileKind.Other

internal fun workspaceFilePath(folder: ByteString, entry: FileEntry): ByteString = folder.child(entry.name)

@Composable
internal fun FilesPage(host: FilesHost, onClose: () -> Unit) {
    val supported = host.supported
    val back = { if (!host.back()) onClose() }
    BackHandler(onBack = back)
    LifecycleStartEffect(host) {
        if (supported) {
            host.attach()
            host.start()
        }
        onStopOrDispose {
            if (supported) host.detach()
        }
    }
    val transferUi = retain(host) { WorkspaceFileTransferUi() }
    val transferActions = rememberWorkspaceFileTransferActions(host, transferUi)
    val opened = host.opened
    val openedPath = host.openedPath
    if (opened != null && openedPath != null) {
        val file = remember(host, opened, openedPath) { WorkspaceFile(openedPath, opened, host::read) }
        AttachmentViewer(
            listOf(file), 0, host::closeFile,
            actions = { preview -> WorkspaceFileActions(file, host, transferActions, preview) },
            footer = { WorkspaceFileTransferStatus(host, showBlocked = true) },
        )
    }
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        FilesBar(host, back)
        if (!supported) {
            Box(Modifier.weight(1f).fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                Text(stringResource(R.string.files_unsupported), style = CoderTheme.type.body,
                    color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
            }
        } else {
            val shown = host.results ?: host.listing
            if (shown == null) {
                val failure = host.failure
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    when {
                        host.loading -> CoderSpinner()
                        failure != null -> FilesError(failure, host::retry, Modifier.fillMaxWidth())
                        else -> CoderSpinner()
                    }
                }
            } else {
                FilesBrowser(host, shown, Modifier.weight(1f).fillMaxWidth())
            }
        }
        WorkspaceFileTransferStatus(host, Modifier.fillMaxWidth())
    }
}

@Composable
private fun FilesBar(host: FilesHost, onBack: () -> Unit) {
    val supported = host.supported
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) {
            Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
        }
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.files_title), style = CoderTheme.type.listTitle,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(host.title, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (supported && host.loading && host.listing != null) {
            Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                CoderSpinner(size = 20.dp, label = null)
            }
        } else {
            IconButton(onClick = host::refresh, enabled = supported) {
                Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.git_refresh))
            }
        }
    }
}

@Composable
private fun FilesBrowser(host: FilesHost, listing: Listing, modifier: Modifier) {
    val dates = remember {
        DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT, FormatStyle.SHORT)
            .withLocale(Locale.getDefault()).withZone(ZoneId.systemDefault())
    }
    val listState = rememberSaveable(listing.folder, host.searched, saver = LazyListState.Saver) { LazyListState() }
    val folder = listing.folder
    val focusManager = LocalFocusManager.current
    Column(modifier) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = host::up, enabled = folder.parent() != null) {
                Icon(painterResource(R.drawable.ic_up), stringResource(R.string.files_parent))
            }
            Text(fileNameText(folder.utf8()), Modifier.weight(1f).padding(horizontal = 4.dp),
                style = CoderTheme.type.code, maxLines = 1, overflow = TextOverflow.StartEllipsis)
        }
        SearchField(host.query, { value ->
            host.query = value
            if (value.isEmpty()) host.cancelSearch()
        }, stringResource(R.string.files_search_placeholder),
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), onGo = {
                host.search()
                focusManager.clearFocus()
            })
        host.failure?.let { FilesError(it, host::retry, Modifier.fillMaxWidth()) }
        host.searchFailure?.let { FilesError(it, host::search, Modifier.fillMaxWidth()) }
        if (host.searching) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                CoderSpinner(size = 20.dp, label = null)
                Text(stringResource(R.string.files_searching), Modifier.weight(1f).padding(start = 8.dp),
                    style = CoderTheme.type.bodySmall)
                TextButton(onClick = host::cancelSearch) {
                    Text(stringResource(R.string.files_cancel))
                }
            }
        }
        LazyColumn(state = listState, modifier = Modifier.weight(1f).fillMaxWidth()) {
            if (listing.entries.isEmpty() && !host.searching && host.failure == null && host.searchFailure == null) {
                item {
                    Text(stringResource(if (host.results != null) R.string.files_empty_search else R.string.files_empty_folder),
                        Modifier.fillMaxWidth().padding(24.dp), style = CoderTheme.type.body,
                        color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
                }
            }
            items(listing.entries) { entry ->
                FileRow(entry, folder, dates, host::open, onFile = {
                    host.openFile(workspaceFilePath(folder, it), it)
                })
            }
            if (listing.more) item {
                Text(stringResource(if (host.results != null) R.string.files_more_results else R.string.files_more_entries),
                    Modifier.fillMaxWidth().padding(16.dp), style = CoderTheme.type.caption,
                    color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
            }
        }
    }
}

@Composable
private fun FilesError(failure: Exception, retry: () -> Unit, modifier: Modifier) {
    val message = filesMessage(failure)
    Row(modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(message.render(), Modifier.weight(1f), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentDestructive, maxLines = 3)
        TextButton(onClick = retry) { Text(stringResource(R.string.chat_retry)) }
    }
}

@Composable
private fun FilesMessage.render(): String {
    val value = text
    if (value != null) return value
    val name = tool
    return if (name == null) stringResource(resource) else stringResource(resource, name)
}

@Composable
private fun FileRow(
    entry: FileEntry,
    folder: ByteString,
    dates: DateTimeFormatter,
    onOpen: (ByteString) -> Unit,
    onFile: (FileEntry) -> Unit = {},
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val context = LocalContext.current
    val clickable = filesEntryClickable(entry)
    val modifier = Modifier.fillMaxWidth()
        .then(if (clickable) Modifier.clickable(role = Role.Button, onClick = {
            if (entry.kind == FileKind.Folder) onOpen(folder.child(entry.name)) else onFile(entry)
        }) else Modifier)
        .then(if (clickable) Modifier else Modifier.alpha(0.6f))
        .heightIn(min = 56.dp)
        .padding(horizontal = 16.dp, vertical = 8.dp)
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(if (entry.kind == FileKind.Folder) R.drawable.ic_folder else R.drawable.ic_file), null,
            Modifier.size(24.dp), tint = colors.contentSecondary)
        Column(Modifier.weight(1f).padding(start = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(fileNameText(entry.text), Modifier.weight(1f), style = type.body,
                    maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                if (entry.link) Icon(painterResource(R.drawable.ic_link), stringResource(R.string.files_link),
                    Modifier.padding(start = 4.dp).size(14.dp), tint = colors.contentSecondary)
            }
            val date = dates.format(Instant.ofEpochSecond(entry.modified))
            val details = when (entry.kind) {
                FileKind.Folder -> date
                FileKind.File -> stringResource(R.string.files_size_date,
                    Formatter.formatShortFileSize(context, entry.size), date)
                FileKind.Other -> stringResource(R.string.files_cannot_open)
            }
            Text(details, style = type.caption, color = colors.contentSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
