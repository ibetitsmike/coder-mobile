package com.coder.agents.ui

import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Process
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.border
import androidx.compose.foundation.draganddrop.dragAndDropTarget
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draganddrop.DragAndDropEvent
import androidx.compose.ui.draganddrop.DragAndDropTarget
import androidx.compose.ui.draganddrop.toAndroidDragEvent
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.dp
import com.coder.agents.conversation.DraftFile
import com.coder.agents.ui.theme.CoderTheme

internal fun ClipData.attachments(context: Context, release: () -> Unit = {}): List<DraftFile> {
    val uris = (0 until itemCount).mapNotNull { getItemAt(it).uri }.filter {
        it.scheme == ContentResolver.SCHEME_CONTENT && !it.authority.isNullOrBlank()
    }
    if (uris.isEmpty()) return emptyList()
    val access = context.checkUriPermissions(uris, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION)
    val readable = uris.filterIndexed { i, _ -> access[i] == PackageManager.PERMISSION_GRANTED }
    val transfer = ClipTransfer(readable.size, release)
    val resolver = context.applicationContext.contentResolver
    return readable.map { DraftFile(AttachmentFile(resolver, it, transfer)) }
}

@Composable
internal fun Modifier.composerDrop(enabled: Boolean, shape: Shape, attach: (List<DraftFile>) -> Unit): Modifier {
    val activity = LocalActivity.current ?: return this
    if (!enabled) return this
    var hovering by remember { mutableStateOf(false) }
    val accept by rememberUpdatedState(attach)
    val target = remember(activity) {
        object : DragAndDropTarget {
            override fun onEntered(event: DragAndDropEvent) { hovering = true }
            override fun onExited(event: DragAndDropEvent) { hovering = false }
            override fun onEnded(event: DragAndDropEvent) { hovering = false }
            override fun onDrop(event: DragAndDropEvent): Boolean {
                hovering = false
                val drop = event.toAndroidDragEvent()
                val clip = drop.clipData ?: return false
                val grant = activity.requestDragAndDropPermissions(drop) ?: return false
                val files = clip.attachments(activity, grant::release)
                if (files.isEmpty()) {
                    grant.release()
                    return false
                }
                accept(files)
                return true
            }
        }
    }
    val area = dragAndDropTarget(shouldStartDragAndDrop = { true }, target = target)
    return if (hovering) area.border(2.dp, CoderTheme.colors.contentLink, shape) else area
}
