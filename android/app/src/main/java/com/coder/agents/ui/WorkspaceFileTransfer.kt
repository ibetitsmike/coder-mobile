package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.text.format.Formatter
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.CreateDocument
import androidx.activity.result.contract.ActivityResultContracts.OpenDocument
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.coder.agents.R
import com.coder.agents.conversation.pdf
import com.coder.agents.conversation.unknownMedia
import com.coder.agents.conversation.uploadName
import com.coder.agents.conversation.video
import com.coder.agents.conversation.viewable
import com.coder.agents.files.ChangeUnknown
import com.coder.agents.files.FileChanged
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileNotSaved
import com.coder.agents.files.SourceFailed
import com.coder.agents.files.FileTransfer
import com.coder.agents.files.FileTransfers
import com.coder.agents.files.FilesHost
import com.coder.agents.files.fileName
import com.coder.agents.files.fileNameText
import com.coder.agents.files.ShareTarget
import com.coder.agents.files.TransferBlock
import com.coder.agents.files.Transfers
import com.coder.agents.files.UploadQuestion
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.newShareFile
import com.coder.agents.workspaceShareDirectory
import java.io.FileOutputStream
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okio.ByteString

internal data class WorkspaceTransferRequest(
    val path: ByteString,
    val name: String,
)

/** Picker state survives a rotation with the files host. */
internal class WorkspaceFileTransferUi {
    var pendingDownload by mutableStateOf<WorkspaceTransferRequest?>(null)
    var pendingUploadFolder by mutableStateOf<ByteString?>(null)
    var uploadStarting by mutableStateOf(false)
}

internal data class WorkspaceFileTransferActions(
    val download: (WorkspaceFile) -> Unit,
    val share: (WorkspaceFile, FilePreview?) -> Unit,
)

internal fun workspaceFileActionsVisible(file: ViewerFile, preview: FilePreview?): Boolean {
    if (file.expired) return false
    return when (preview?.failure?.message) {
        R.string.files_file_gone, R.string.files_file_denied -> false
        else -> true
    }
}

internal fun workspaceFileActionsShown(
    file: ViewerFile,
    preview: FilePreview?,
    transfers: Transfers?,
): Boolean = transfers !is Transfers.Blocked && workspaceFileActionsVisible(file, preview)

internal fun fileTransferRunning(current: FileTransfer?): Boolean =
    current?.state is FileTransfer.State.Running || current?.state is FileTransfer.State.Asking

internal fun workspaceFileActionsEnabled(transfers: Transfers?, current: FileTransfer?): Boolean {
    return transfers == Transfers.Allowed && !fileTransferRunning(current)
}

internal fun workspaceUploadName(name: String?): String {
    val value = name.orEmpty()
    return if (fileName(value) != null) value else uploadName(value)
}

internal fun uploadFailureMessage(error: Exception, name: String? = null): FilesMessage = when (error) {
    is SourceFailed -> FilesMessage(R.string.files_upload_source_failed)
    is FileChanged -> FilesMessage(R.string.files_upload_changed)
    is ChangeUnknown -> FilesMessage(R.string.files_upload_unknown, name = name.orEmpty())
    is FileFailure -> fileChangeMessage(error, name)
    else -> FilesMessage(R.string.files_upload_stopped)
}

internal fun workspaceShareMedia(media: String, preview: FilePreview?): String {
    if (preview?.failure != null) return unknownMedia
    val hasPreview = if (preview == null) media.viewable else {
        preview.text != null || preview.image != null || media.pdf || media.video
    }
    return if (hasPreview) media else unknownMedia
}

internal fun transferBlockMessage(reason: TransferBlock): Int = when (reason) {
    TransferBlock.Agent -> R.string.files_transfer_blocked_agent
    TransferBlock.Deployment -> R.string.files_transfer_blocked_deployment
    TransferBlock.Template -> R.string.files_transfer_blocked_template
}

internal fun transferFailureMessage(error: Exception): Int = when (error) {
    is FileChanged -> R.string.files_transfer_changed
    is FileNotSaved -> R.string.files_transfer_not_saved
    is FileFailure -> when (error.end) {
        FileEnd.Gone -> R.string.files_file_gone
        FileEnd.Denied -> R.string.files_file_denied
        else -> R.string.files_transfer_stopped
    }
    else -> R.string.files_transfer_stopped
}

private fun WorkspaceFile.transferRequest() = WorkspaceTransferRequest(path, name)

@Composable
internal fun rememberWorkspaceFileTransferActions(
    host: FilesHost,
    ui: WorkspaceFileTransferUi,
): WorkspaceFileTransferActions {
    val context = LocalContext.current
    val application = context.applicationContext
    val picker = rememberLauncherForActivityResult(CreateDocument(unknownMedia)) { uri ->
        val pending = ui.pendingDownload ?: return@rememberLauncherForActivityResult
        ui.pendingDownload = null
        if (uri == null) return@rememberLauncherForActivityResult
        startWorkspaceDownload(host, pending, uri, application)
    }
    val download: (WorkspaceFile) -> Unit = { file ->
        if (ui.pendingDownload == null) {
            val request = file.transferRequest()
            ui.pendingDownload = request
            try {
                picker.launch(uploadName(request.name))
            } catch (_: ActivityNotFoundException) {
                ui.pendingDownload = null
                showDownloadFailed(context, request.name)
            } catch (_: RuntimeException) {
                ui.pendingDownload = null
                showDownloadFailed(context, request.name)
            }
        }
    }
    val share: (WorkspaceFile, FilePreview?) -> Unit = { file, preview ->
        val request = file.transferRequest()
        val root = workspaceShareDirectory(application, host.origin)
        val target = newShareFile(root, uploadName(request.name))
        val directory = target.parentFile!!
        val transfer = FileTransfer(
            request.name,
            ShareTarget(target, workspaceShareMedia(file.media, preview), host),
        )
        host.fileTransfers.start(
            transfer, host.newSession(), request.path,
            open = {
                if (!root.deleteRecursively() && root.exists()) {
                    throw IOException("Could not clear share directory")
                }
                if (!directory.mkdirs() && !directory.isDirectory) {
                    throw IOException("Could not create share directory")
                }
                FileOutputStream(target)
            },
            discard = { directory.deleteRecursively() },
        )
    }
    val current = host.fileTransfers.current
    val state = current?.state
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    LaunchedEffect(current, state, lifecycle) {
        host.fileTransfers.openFinishedShare(host, lifecycle.isAtLeast(Lifecycle.State.RESUMED)) {
            openWorkspaceShare(context, it)
        }
    }
    return remember(host, ui, context, picker) { WorkspaceFileTransferActions(download, share) }
}

private data class WorkspaceUploadMetadata(
    val name: String?,
    val size: Long?,
    val failure: Exception? = null,
)

@Composable
internal fun rememberWorkspaceUploadPicker(
    host: FilesHost,
    ui: WorkspaceFileTransferUi,
): () -> Unit {
    val context = LocalContext.current
    val application = context.applicationContext
    val picker = rememberLauncherForActivityResult(OpenDocument()) { uri ->
        val folder = ui.pendingUploadFolder
        ui.pendingUploadFolder = null
        if (uri == null) {
            ui.uploadStarting = false
            return@rememberLauncherForActivityResult
        }
        if (folder == null || uri.scheme != ContentResolver.SCHEME_CONTENT) {
            ui.uploadStarting = false
            showUploadFailed(context)
            return@rememberLauncherForActivityResult
        }
        host.fileTransfers.scope.launch {
            try {
                val metadata = withContext(Dispatchers.IO) {
                    readWorkspaceUploadMetadata(application.contentResolver, uri)
                }
                if (!startWorkspaceUpload(host, folder, uri, metadata, application)) {
                    showUploadFailed(context)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                showUploadFailed(context)
            } finally {
                ui.uploadStarting = false
            }
        }
    }
    val choose: () -> Unit = {
        val folder = host.listing?.folder
        if (folder != null && ui.pendingUploadFolder == null && !ui.uploadStarting) {
            ui.pendingUploadFolder = folder
            ui.uploadStarting = true
            try {
                picker.launch(arrayOf("*/*"))
            } catch (_: RuntimeException) {
                ui.pendingUploadFolder = null
                ui.uploadStarting = false
                showUploadFailed(context)
            }
        }
    }
    return choose
}

private fun startWorkspaceUpload(
    host: FilesHost,
    folder: ByteString,
    uri: android.net.Uri,
    metadata: WorkspaceUploadMetadata,
    context: Context,
): Boolean {
    val displayName = workspaceUploadName(metadata.name)
    val rawName = fileName(displayName) ?: return false
    val transfer = FileTransfer(
        displayName,
        download = false,
        workspaceId = host.workspaceId,
        agentId = host.agentId,
    )
    transfer.progress(0, metadata.size)
    val entries = host.listing?.takeIf { it.folder == folder }?.entries.orEmpty()
    return host.fileTransfers.upload(transfer, host.changes, folder, rawName, entries = entries, open = {
        metadata.failure?.let { throw it }
        context.contentResolver.openInputStream(uri) ?: throw IOException("Could not open document")
    })
}

private fun readWorkspaceUploadMetadata(
    resolver: ContentResolver,
    uri: android.net.Uri,
): WorkspaceUploadMetadata {
    val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
    var name: String? = null
    var size: Long? = null
    try {
        resolver.query(uri, columns, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameColumn = cursor.getColumnIndex(columns[0])
                if (nameColumn >= 0 && !cursor.isNull(nameColumn)) name = cursor.getString(nameColumn)
                val sizeColumn = cursor.getColumnIndex(columns[1])
                if (sizeColumn >= 0 && !cursor.isNull(sizeColumn)) {
                    size = cursor.getLong(sizeColumn).takeIf { it >= 0 }
                }
            }
        }
    } catch (e: Exception) {
        return WorkspaceUploadMetadata(null, null, e)
    }
    return WorkspaceUploadMetadata(name, size)
}

private fun showUploadFailed(context: Context) {
    Toast.makeText(context, context.getString(R.string.files_upload_source_failed), Toast.LENGTH_LONG).show()
}

private fun showDownloadFailed(context: Context, name: String) {
    Toast.makeText(context, context.getString(R.string.attach_download_failed, name), Toast.LENGTH_LONG).show()
}

private fun startWorkspaceDownload(
    host: FilesHost,
    pending: WorkspaceTransferRequest,
    uri: android.net.Uri,
    context: Context,
) {
    if (uri.scheme != ContentResolver.SCHEME_CONTENT) {
        Toast.makeText(context, context.getString(R.string.attach_download_failed, pending.name), Toast.LENGTH_LONG).show()
        return
    }
    val transfer = FileTransfer(pending.name)
    val started = host.fileTransfers.start(
        transfer, host.newSession(), pending.path,
        open = {
            context.contentResolver.openOutputStream(uri, "wt") ?: throw IOException("Could not open document")
        },
        discard = {
            if (uri.scheme == ContentResolver.SCHEME_CONTENT) {
                val _ = runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
            }
        },
    )
    if (!started) {
        val _ = runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
    }
}

private fun openWorkspaceShare(context: Context, transfer: FileTransfer) {
    val share = transfer.share ?: return
    try {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.camera", share.file)
        val send = Intent(Intent.ACTION_SEND).setType(share.media).putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(transfer.name, uri)
        context.startActivity(Intent.createChooser(send, context.getString(R.string.files_share)))
    } catch (_: Exception) {
        share.file.parentFile?.deleteRecursively()
    }
}

@Composable
internal fun WorkspaceFileActions(
    file: WorkspaceFile,
    host: FilesHost,
    actions: WorkspaceFileTransferActions,
    preview: FilePreview?,
) {
    if (!workspaceFileActionsShown(file, preview, host.transfers)) return
    val enabled = workspaceFileActionsEnabled(host.transfers, host.fileTransfers.current)
    val share = stringResource(R.string.files_share_name, file.displayName())
    val download = stringResource(R.string.attach_download_name, file.displayName())
    Row {
        IconButton({ actions.share(file, preview) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_action_share), share, Modifier.size(20.dp),
                tint = CoderTheme.colors.contentSecondary.copy(alpha = if (enabled) 1f else 0.38f))
        }
        IconButton({ actions.download(file) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_download), download, Modifier.size(20.dp),
                tint = CoderTheme.colors.contentSecondary.copy(alpha = if (enabled) 1f else 0.38f))
        }
    }
}

@Composable
internal fun WorkspaceUploadQuestion(host: FilesHost) {
    val transfers = host.fileTransfers
    val transfer = transfers.current ?: return
    if (transfer.download || transfer.workspaceId != host.workspaceId || transfer.agentId != host.agentId) return
    val asking = transfer.state as? FileTransfer.State.Asking ?: return
    val name = fileNameText(transfer.name)
    when (asking.reason) {
        UploadQuestion.UnusualName -> AlertDialog(
            onDismissRequest = transfers::cancel,
            properties = DialogProperties(dismissOnClickOutside = false),
            title = { Text(stringResource(R.string.files_upload_unusual_name_title, name), style = CoderTheme.type.heading) },
            text = { Text(stringResource(R.string.files_upload_unusual_name_text), style = CoderTheme.type.body) },
            confirmButton = {
                TextButton(onClick = transfers::confirmUpload) { Text(stringResource(R.string.files_upload_confirm)) }
            },
            dismissButton = {
                TextButton(onClick = transfers::cancel) { Text(stringResource(R.string.files_cancel)) }
            },
        )
        FileEnd.Exists -> AlertDialog(
            onDismissRequest = transfers::cancel,
            properties = DialogProperties(dismissOnClickOutside = false),
            title = { Text(stringResource(R.string.files_upload_exists_title, name), style = CoderTheme.type.heading) },
            text = {
                Text(
                    stringResource(
                        if (asking.canReplace) R.string.files_upload_exists_text
                        else R.string.files_upload_folder_text
                    ),
                    style = CoderTheme.type.body,
                )
            },
            confirmButton = {
                if (asking.canReplace) {
                    TextButton(onClick = transfers::replace,
                        colors = ButtonDefaults.textButtonColors(contentColor = CoderTheme.colors.contentDestructive)) {
                        Text(stringResource(R.string.files_replace))
                    }
                }
            },
            dismissButton = {
                Row {
                    TextButton(onClick = transfers::keepBoth) { Text(stringResource(R.string.files_keep_both)) }
                    TextButton(onClick = transfers::cancel) { Text(stringResource(R.string.files_cancel)) }
                }
            },
        )
        FileEnd.Link -> AlertDialog(
            onDismissRequest = transfers::cancel,
            properties = DialogProperties(dismissOnClickOutside = false),
            title = { Text(stringResource(R.string.files_upload_link_title, name), style = CoderTheme.type.heading) },
            text = { Text(stringResource(R.string.files_upload_link_text), style = CoderTheme.type.body) },
            confirmButton = {
                TextButton(onClick = transfers::keepBoth) { Text(stringResource(R.string.files_keep_both)) }
            },
            dismissButton = {
                TextButton(onClick = transfers::cancel) { Text(stringResource(R.string.files_cancel)) }
            },
        )
        else -> {
        }
    }
}

@Composable
internal fun WorkspaceFileTransferStatus(
    host: FilesHost,
    modifier: Modifier = Modifier,
    showBlocked: Boolean = false,
) {
    val transfer = host.fileTransfers.current
    when {
        transfer != null -> FileTransferStatus(transfer, host.fileTransfers, modifier)
        showBlocked -> {
            val blocked = host.transfers as? Transfers.Blocked
            if (blocked != null) TransferNote(stringResource(transferBlockMessage(blocked.reason)), modifier)
        }
    }
}

@Composable
private fun TransferNote(text: String, modifier: Modifier) {
    Text(text, modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
}

@Composable
private fun FileTransferStatus(transfer: FileTransfer, transfers: FileTransfers, modifier: Modifier) {
    val name = fileNameText(transfer.name)
    when (val state = transfer.state) {
        FileTransfer.State.Running, is FileTransfer.State.Asking ->
            RunningTransferStatus(transfer, transfers, modifier)
        FileTransfer.State.Finished -> TransferResult(
            if (transfer.download) stringResource(R.string.files_transfer_saved, name)
            else stringResource(R.string.files_uploaded, name),
            transfers, transfer, modifier, failure = false,
        )
        is FileTransfer.State.Failed -> TransferResult(
            if (transfer.download) stringResource(transferFailureMessage(state.error))
            else uploadFailureMessage(state.error, name).render(),
            transfers, transfer, modifier, failure = true,
        )
    }
}

@Composable
private fun RunningTransferStatus(transfer: FileTransfer, transfers: FileTransfers, modifier: Modifier) {
    val context = LocalContext.current
    val total = transfer.total
    val name = fileNameText(transfer.name)
    val title = when {
        transfer.share != null -> stringResource(R.string.files_transfer_preparing, name)
        !transfer.download -> stringResource(R.string.files_uploading, name)
        else -> stringResource(R.string.files_transfer_downloading, name)
    }
    val fraction = total?.takeIf { it > 0 }?.let { (transfer.done.toFloat() / it).coerceIn(0f, 1f) }
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        val titleModifier = if (transfer.done == 0L) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier
        Text(title, titleModifier, style = CoderTheme.type.bodySmall)
        if (total != null) {
            Text(stringResource(R.string.files_transfer_progress,
                Formatter.formatShortFileSize(context, transfer.done), Formatter.formatShortFileSize(context, total)),
                style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        } else if (!transfer.download) {
            Text(Formatter.formatShortFileSize(context, transfer.done),
                style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        if (fraction == null) LinearProgressIndicator(Modifier.fillMaxWidth())
        else LinearProgressIndicator({ fraction }, Modifier.fillMaxWidth())
        TextButton({ if (transfers.current === transfer) transfers.cancel() }, Modifier.align(Alignment.End)) {
            Text(stringResource(R.string.files_cancel))
        }
    }
}

@Composable
private fun TransferResult(
    text: String,
    transfers: FileTransfers,
    transfer: FileTransfer,
    modifier: Modifier,
    failure: Boolean,
) {
    Row(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
            style = CoderTheme.type.bodySmall,
            color = if (failure) CoderTheme.colors.contentDestructive else CoderTheme.colors.contentPrimary)
        TextButton({ if (transfers.current === transfer) transfers.dismiss() }) {
            Text(stringResource(R.string.terminal_dismiss))
        }
    }
}
