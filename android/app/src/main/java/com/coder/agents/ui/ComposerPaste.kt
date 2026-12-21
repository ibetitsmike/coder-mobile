package com.coder.agents.ui

import android.content.ClipboardManager
import androidx.compose.foundation.text.contextmenu.builder.item
import androidx.compose.foundation.text.contextmenu.data.TextContextMenuKeys
import androidx.compose.foundation.text.contextmenu.modifier.appendTextContextMenuComponents
import androidx.compose.foundation.text.contextmenu.modifier.filterTextContextMenuComponents
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.pasteText
import androidx.compose.ui.semantics.semantics
import com.coder.agents.conversation.DraftFile
import com.coder.agents.conversation.pastedAttachment

private object ComposerPasteKey

@Composable
internal fun Modifier.composerPaste(
    enabled: Boolean,
    attach: (List<DraftFile>) -> Unit,
    insert: (String) -> Unit,
): Modifier {
    if (!enabled) return this
    val context = LocalContext.current
    val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return this
    val label = stringResource(android.R.string.paste)
    fun paste(inline: Boolean): Boolean {
        val clip = clipboard.primaryClip ?: return false
        val files = clip.attachments(context)
        if (files.isNotEmpty()) {
            attach(files)
            return true
        }
        val text = (0 until clip.itemCount).firstNotNullOfOrNull { clip.getItemAt(it).text?.toString()?.takeIf(String::isNotEmpty) }
            ?: return false
        val file = if (inline) null else pastedAttachment(text)
        if (file == null) insert(text) else attach(listOf(file))
        return true
    }
    return filterTextContextMenuComponents { it.key != TextContextMenuKeys.PasteKey }
        .appendTextContextMenuComponents {
            if (clipboard.hasPrimaryClip()) item(ComposerPasteKey, label) {
                paste(false)
                close()
            }
        }
        .semantics { pasteText { paste(false) } }
        .onPreviewKeyEvent { event ->
            val shortcut = when (event.key) {
                Key.V -> event.isCtrlPressed || event.isMetaPressed
                Key.Insert -> event.isShiftPressed && !event.isCtrlPressed && !event.isMetaPressed
                Key.Paste -> true
                else -> false
            }
            if (shortcut && event.type == KeyEventType.KeyDown) {
                if (event.nativeKeyEvent.repeatCount == 0) paste(event.key == Key.V && event.isShiftPressed)
                true
            } else false
        }
}
