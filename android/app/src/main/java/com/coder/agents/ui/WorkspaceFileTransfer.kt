package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.provider.DocumentsContract
import android.text.format.Formatter
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.CreateDocument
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
import com.coder.agents.files.FileChanged
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileNotSaved
import com.coder.agents.files.FileTransfer
import com.coder.agents.files.FileTransfers
import com.coder.agents.files.FilesHost
import com.coder.agents.files.TransferBlock
import com.coder.agents.files.Transfers
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaceShareDirectory
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import okio.ByteString

internal data class WorkspaceTransferRequest(
    val path: ByteString,
    val name: String,
    val media: String,
)

internal data class PendingWorkspaceShare(
    val request: WorkspaceTransferRequest,
    val directory: File,
    val file: File,
    val transfer: FileTransfer,
)

/** Picker and chooser state survives a rotation with the files host. */
internal class WorkspaceFileTransferUi {
    var pendingDownload by mutableStateOf<WorkspaceTransferRequest?>(null)
    var pendingShare by mutableStateOf<PendingWorkspaceShare?>(null)
    var shareOpened by mutableStateOf(false)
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

internal fun workspaceFileActionsEnabled(transfers: Transfers?, current: FileTransfer?): Boolean {
    val running = current?.state is FileTransfer.State.Running
    return transfers == Transfers.Allowed && !running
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

private fun WorkspaceFile.transferRequest() = WorkspaceTransferRequest(path, name, media)

@Composable
internal fun rememberWorkspaceFileTransferActions(
    host: FilesHost,
    ui: WorkspaceFileTransferUi,
): WorkspaceFileTransferActions {
    val context = LocalContext.current
    val picker = rememberLauncherForActivityResult(CreateDocument(unknownMedia)) { uri ->
        val pending = ui.pendingDownload ?: return@rememberLauncherForActivityResult
        ui.pendingDownload = null
        if (uri == null) return@rememberLauncherForActivityResult
        startWorkspaceDownload(host, pending, uri, context)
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
        if (ui.pendingShare == null) {
            val request = file.transferRequest()
            val directory = workspaceShareDirectory(context)
            val target = File(directory, uploadName(request.name))
            val transfer = FileTransfer(request.name, host.workspaceId, host.agentId, share = true)
            val pending = PendingWorkspaceShare(
                request.copy(media = workspaceShareMedia(file.media, preview)), directory, target, transfer,
            )
            ui.pendingShare = pending
            ui.shareOpened = false
            val started = host.fileTransfers.start(
                transfer, host.newTransferFiles(), request.path,
                open = {
                    if (!directory.deleteRecursively() && directory.exists()) {
                        throw IOException("Could not clear share directory")
                    }
                    if (!directory.mkdirs() && !directory.isDirectory) {
                        throw IOException("Could not create share directory")
                    }
                    FileOutputStream(target)
                },
                discard = { directory.deleteRecursively() },
            )
            if (!started && ui.pendingShare === pending) ui.pendingShare = null
        }
    }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val pendingShare = ui.pendingShare
    val shareState = pendingShare?.transfer?.state
    val currentTransfer = host.fileTransfers.current
    LaunchedEffect(lifecycle, pendingShare, shareState, currentTransfer, ui.shareOpened) {
        val pending = pendingShare ?: return@LaunchedEffect
        if (shareState is FileTransfer.State.Failed ||
            currentTransfer !== pending.transfer && shareState == FileTransfer.State.Finished) {
            pending.directory.deleteRecursively()
            if (ui.pendingShare === pending) ui.pendingShare = null
            return@LaunchedEffect
        }
        if (lifecycle.isAtLeast(Lifecycle.State.RESUMED) && currentTransfer === pending.transfer &&
            shareState == FileTransfer.State.Finished && !ui.shareOpened) {
            ui.shareOpened = true
            openWorkspaceShare(context, host, ui, pending)
        }
    }
    return remember(host, ui, context, picker) { WorkspaceFileTransferActions(download, share) }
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
    val transfer = FileTransfer(pending.name, host.workspaceId, host.agentId, share = false)
    val started = host.fileTransfers.start(
        transfer, host.newTransferFiles(), pending.path,
        open = {
            context.contentResolver.openOutputStream(uri, "wt") ?: throw IOException("Could not open document")
        },
        discard = {
            if (uri.scheme == ContentResolver.SCHEME_CONTENT) {
                runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
            }
        },
    )
    if (!started) runCatching { DocumentsContract.deleteDocument(context.contentResolver, uri) }
}

private fun openWorkspaceShare(
    context: Context,
    host: FilesHost,
    ui: WorkspaceFileTransferUi,
    pending: PendingWorkspaceShare,
) {
    try {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.camera", pending.file)
        val send = Intent(Intent.ACTION_SEND).setType(pending.request.media).putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(pending.request.name, uri)
        context.startActivity(Intent.createChooser(send, context.getString(R.string.files_share)))
    } catch (_: Exception) {
        pending.directory.deleteRecursively()
    } finally {
        if (ui.pendingShare === pending) ui.pendingShare = null
        if (host.fileTransfers.current === pending.transfer) host.fileTransfers.dismiss()
    }
}

@Composable
internal fun WorkspaceFileActions(
    file: WorkspaceFile,
    host: FilesHost,
    actions: WorkspaceFileTransferActions,
) {
    val preview = LocalViewerPreview.current
    if (!workspaceFileActionsShown(file, preview, host.transfers)) return
    val enabled = workspaceFileActionsEnabled(host.transfers, host.fileTransfers.current)
    val share = stringResource(R.string.files_share_name, file.displayName())
    val download = stringResource(R.string.attach_download_name, file.displayName())
    Row {
        IconButton({ actions.share(file, preview) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_action_share), share, Modifier.size(20.dp),
                tint = CoderTheme.colors.contentSecondary)
        }
        IconButton({ actions.download(file) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_download), download, Modifier.size(20.dp),
                tint = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
internal fun WorkspaceFileTransferStatus(host: FilesHost, modifier: Modifier = Modifier) {
    val blocked = host.transfers as? Transfers.Blocked
    val transfer = host.fileTransfers.current?.takeIf {
        it.workspaceId == host.workspaceId && it.agentId == host.agentId
    }
    when {
        blocked != null -> TransferNote(stringResource(transferBlockMessage(blocked.reason)), modifier)
        transfer != null -> FileTransferStatus(transfer, host.fileTransfers, modifier)
    }
}

@Composable
private fun TransferNote(text: String, modifier: Modifier) {
    Text(text, modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
}

@Composable
private fun FileTransferStatus(transfer: FileTransfer, transfers: FileTransfers, modifier: Modifier) {
    when (val state = transfer.state) {
        FileTransfer.State.Running -> RunningTransferStatus(transfer, transfers, modifier)
        FileTransfer.State.Finished -> TransferResult(
            stringResource(R.string.files_transfer_saved, transfer.name), transfers, transfer, modifier, failure = false,
        )
        is FileTransfer.State.Failed -> TransferResult(
            stringResource(transferFailureMessage(state.error)), transfers, transfer, modifier, failure = true,
        )
    }
}

@Composable
private fun RunningTransferStatus(transfer: FileTransfer, transfers: FileTransfers, modifier: Modifier) {
    val context = LocalContext.current
    val total = transfer.total
    val title = if (total == null) stringResource(R.string.files_transfer_preparing, transfer.name)
    else stringResource(R.string.files_transfer_downloading, transfer.name)
    val fraction = total?.takeIf { it > 0 }?.let { (transfer.done.toFloat() / it).coerceIn(0f, 1f) }
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        val titleModifier = if (transfer.done == 0L) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier
        Text(title, titleModifier, style = CoderTheme.type.bodySmall)
        if (total != null) {
            Text(stringResource(R.string.files_transfer_progress,
                Formatter.formatShortFileSize(context, transfer.done), Formatter.formatShortFileSize(context, total)),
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
