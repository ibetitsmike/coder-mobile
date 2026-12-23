package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun RestoreComposerKeyboard(open: Boolean) {
    val keyboard = LocalSoftwareKeyboardController.current
    val density = LocalDensity.current
    val ime = WindowInsets.ime
    var restore by remember { mutableStateOf(false) }
    LaunchedEffect(open) {
        if (open) {
            restore = ime.getBottom(density) > 0
            keyboard?.hide()
        } else if (restore) {
            restore = false
            withFrameNanos { }
            keyboard?.show()
        }
    }
}

@Composable
internal fun ComposerMenu(
    enabled: Boolean,
    pick: AttachmentPicker?,
    workspace: String?,
    attachWorkspace: (() -> Unit)?,
    mcp: McpPicker?,
    planning: Boolean,
    toggle: () -> Unit,
    voiceMode: (() -> Unit)? = null,
    extra: @Composable (dismiss: () -> Unit) -> Unit = {},
) {
    var open by remember { mutableStateOf(false) }
    var attachment by remember(open) { mutableStateOf(false) }
    val colors = CoderTheme.colors
    val wide = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() >= railThreshold }
    val label = stringResource(R.string.composer_more)
    RestoreComposerKeyboard(open)
    fun dismiss() { open = false }
    @Composable fun Options() {
        if (attachment && pick != null) {
            ComposerOption(R.string.attach_file, R.drawable.ic_receipt_paperclip) { dismiss(); pick.files() }
            ComposerOption(R.string.attach_photos, R.drawable.ic_image) { dismiss(); pick.photos() }
            pick.camera?.let { camera -> ComposerOption(R.string.attach_camera, R.drawable.ic_camera) { dismiss(); camera() } }
            return
        }
        ComposerOption(R.string.attach_file, R.drawable.ic_receipt_paperclip, enabled = pick != null) { attachment = true }
        ComposerOption(R.string.composer_plan, R.drawable.ic_queue_edit, enabled, checked = planning) { dismiss(); toggle() }
        ComposerOption(R.string.composer_workspace, R.drawable.ic_receipt_monitor, attachWorkspace != null,
            detail = workspace ?: stringResource(R.string.composer_none)) { dismiss(); attachWorkspace?.invoke() }
        ComposerOption(R.string.pinned_mcp, R.drawable.ic_plug, mcp != null,
            detail = stringResource(R.string.composer_mcp_on, mcp?.active ?: 0),
            value = mcp?.takeIf { it.active > 0 }?.let { { McpIcons(it.servers) } }) { dismiss(); mcp?.open?.invoke() }
        if (voiceMode != null) ComposerOption(R.string.voice_mode, R.drawable.ic_waveform) { dismiss(); voiceMode() }
        extra(::dismiss)
    }
    Box {
        IconButton(onClick = { open = true }, enabled = enabled || attachWorkspace != null || pick != null) {
            Icon(painterResource(R.drawable.ic_plus), label, Modifier.size(20.dp), tint = colors.contentSecondary)
        }
        if (open) {
            if (wide) AgentMenu(true, ::dismiss, Modifier.width(344.dp).semantics { paneTitle = label }) {
                Column(Modifier.padding(horizontal = 4.dp)) { Options() }
            } else AgentSheet(onDismissRequest = ::dismiss, modifier = Modifier.semantics { paneTitle = label }) {
                Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 12.dp).padding(bottom = 12.dp)) {
                    Options()
                }
            }
        }
    }
}

@Composable
private fun ComposerOption(title: Int, icon: Int, enabled: Boolean = true, checked: Boolean? = null,
    detail: String? = null, value: (@Composable () -> Unit)? = null, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    DropdownMenuItem(
        text = { Text(stringResource(title), style = CoderTheme.type.body.copy(fontSize = CoderTheme.type.listTitle.fontSize)) },
        onClick = onClick, enabled = enabled, contentPadding = PaddingValues(horizontal = 10.dp),
        modifier = Modifier.heightIn(min = 48.dp).semantics { if (checked != null) selected = checked },
        leadingIcon = { Icon(painterResource(icon), null, Modifier.size(20.dp)) },
        trailingIcon = {
            if (checked == true) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(16.dp))
            if (detail != null) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (value != null) Box(Modifier.semantics { contentDescription = detail }) { value() }
                else Text(detail, Modifier.widthIn(max = 132.dp), style = CoderTheme.type.listSupporting,
                    color = colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(16.dp), tint = colors.contentSecondary)
            }
        },
    )
}
