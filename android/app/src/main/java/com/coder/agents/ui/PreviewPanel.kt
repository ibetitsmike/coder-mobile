package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelPreviews
import com.coder.agents.conversation.PreviewAutoRefresh
import com.coder.agents.conversation.PreviewModel
import com.coder.agents.conversation.PreviewPhase
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.flow.collect

// The panel's Preview tab (iOS PreviewPanelView). The frame is a slot, so the
// design harness can show the screen without a web view.
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun PreviewPanel(previews: PanelPreviews, view: ConversationView, pane: Boolean = false,
    frame: @Composable (PreviewModel, PreviewPhase.Frame, String) -> Unit = { model, phase, title -> PreviewFrame(model, phase, title) }) {
    val tab = previews.active ?: return
    val agent = view.workspace?.agents?.values?.firstOrNull { it.name == tab.target.agentName }
    val ready = !tab.waiting && agent?.connected == true
    val place = LocalPanelPlace.current.takeIf { pane }
    val full = place?.full == true
    if (place != null && full) {
        val widths = LocalPaneWidths.current
        val keys = LocalShortcutHandlers.current
        DisposableEffect(widths, keys, place, previews, tab, ready) {
            val model = if (ready) previews.model(tab) else null
            widths.fullPreview = FullPreview(place, previews.autoRefresh(tab), model?.let { it::reload })
            keys.onEscape = { place.full = false }
            onDispose {
                widths.fullPreview = null
                keys.onEscape = null
            }
        }
    }
    Column(Modifier.fillMaxSize()) {
        val items = previews.tabs.map { PanelCapsule(it.id, it.target.title) }
        if (pane) {
            // The address has the name and the way to close. Without it this line has both.
            if (!full && (items.size > 1 || !ready)) PanelPages(stringResource(R.string.panel_previews), R.drawable.ic_receipt_globe,
                tab.target.title, items, tab.id, previews::select, previews::close)
        } else {
            PanelCapsules(stringResource(R.string.panel_previews), items, tab.id, previews::select, previews::close)
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
        if (tab.waiting) PreviewNotice(stringResource(R.string.preview_waiting), R.string.preview_open) { previews.select(tab.id) }
        else if (!ready) PreviewNotice(stringResource(R.string.preview_agent_disconnected))
        else key(tab.id) {
            val model = previews.model(tab)
            val refresh = previews.autoRefresh(tab)
            val lifecycle = LocalLifecycleOwner.current.lifecycle
            val shouldWatch = refresh.shouldWatch
            LaunchedEffect(model) { model.load() }
            LaunchedEffect(model, refresh) {
                var seen = refresh.changes
                snapshotFlow { refresh.changes }.collect { current ->
                    if (current != seen) {
                        seen = current
                        model.reload()
                    }
                }
            }
            LaunchedEffect(tab.id, tab.target, model, refresh, shouldWatch, lifecycle) {
                if (shouldWatch) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                    previews.watch(tab, refresh)
                }
            }
            if (!pane) {
                PreviewHeader(model, refresh)
                HorizontalDivider(color = CoderTheme.colors.borderDefault)
            }
            Box(Modifier.weight(1f)) {
                when (val phase = model.phase) {
                    PreviewPhase.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        CoderSpinner(24.dp, label = stringResource(R.string.preview_loading))
                    }
                    is PreviewPhase.Failed -> PreviewNotice(phase.message?.ifBlank { null } ?: stringResource(R.string.preview_load_failed), action = model::reload)
                    is PreviewPhase.Frame -> frame(model, phase, tab.target.title)
                }
            }
            // Below the page, not over it: the app cannot know where a page inside the frame ends.
            if (place != null && !full && !WindowInsets.isImeVisible) PreviewAddress(model, refresh, tab.target.title, place) { previews.close(tab.id) }
        }
    }
}

@Composable
private fun PreviewAddress(model: PreviewModel, refresh: PreviewAutoRefresh, title: String, place: PanelPlace, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    var menu by remember { mutableStateOf(false) }
    val help = refresh.help?.takeIf { refresh.offered }?.let { stringResource(it) }
    Row(Modifier.fillMaxWidth().padding(8.dp).clip(CircleShape).background(colors.surfaceRaised)
        .border(1.dp, colors.borderDefault, CircleShape).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) {
            Column(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(CircleShape)
                .clickable(role = Role.Button, onClickLabel = stringResource(R.string.preview_options)) { menu = true }
                .padding(horizontal = 12.dp), verticalArrangement = Arrangement.Center) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(model.host ?: title, Modifier.weight(1f, fill = false), style = CoderTheme.type.caption,
                        color = colors.contentPrimary, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    Icon(painterResource(R.drawable.ic_conversation_chevron), null,
                        Modifier.size(12.dp).graphicsLayer { rotationZ = 90f }, tint = colors.contentSecondary)
                }
                if (help != null) Text(stringResource(refresh.label), style = CoderTheme.type.caption, color = colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = colors.surfaceRaised) {
                Text(title, Modifier.padding(horizontal = 12.dp, vertical = 8.dp).widthIn(max = 280.dp).semantics { heading() },
                    style = CoderTheme.type.bodySmall, color = colors.contentPrimary)
                if (refresh.offered) {
                    AutoRefreshSwitch(refresh, stringResource(refresh.label), help, Modifier.fillMaxWidth().padding(horizontal = 12.dp))
                    if (help != null) Text(help, Modifier.padding(start = 12.dp, end = 12.dp, bottom = 8.dp).widthIn(max = 280.dp)
                        .clearAndSetSemantics {}, style = CoderTheme.type.caption, color = colors.contentSecondary)
                }
                DropdownMenuItem(text = { Text(stringResource(R.string.panel_close_tab, title), style = CoderTheme.type.bodySmall,
                    color = colors.contentDestructive) },
                    leadingIcon = { Icon(painterResource(R.drawable.ic_queue_remove), null, Modifier.size(20.dp), tint = colors.contentDestructive) },
                    onClick = {
                        menu = false
                        onClose()
                    })
            }
        }
        FullSizeButton(place)
        PanelButton(R.drawable.ic_git_refresh, stringResource(R.string.preview_reload), onClick = model::reload)
    }
}

@Composable
private fun PreviewHeader(model: PreviewModel, refresh: PreviewAutoRefresh) {
    val host = model.host.orEmpty()
    val offered = refresh.offered
    val label = if (offered) stringResource(refresh.label) else ""
    val helpResource = if (offered) refresh.help else null
    val help = if (helpResource != null) stringResource(helpResource) else null
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val hostWidth = remember(host, density) {
        with(density) { measurer.measure(host, CoderTheme.type.caption).size.width.toDp() }
    }
    val switchWidth = remember(label, density) {
        if (label.isEmpty()) 0.dp else with(density) {
            measurer.measure(label, CoderTheme.type.caption).size.width.toDp() + 60.dp
        }
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // Measure the unwrapped text so large fonts can move the switch below.
        val stacked = offered && hostWidth + switchWidth + 64.dp > maxWidth - 20.dp
        Column(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(host, Modifier.weight(1f), style = CoderTheme.type.caption, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                if (offered && !stacked) AutoRefreshSwitch(refresh, label, help)
                IconButton(onClick = model::reload) {
                    Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.preview_reload), Modifier.size(18.dp),
                        tint = CoderTheme.colors.contentSecondary)
                }
            }
            if (offered && stacked) AutoRefreshSwitch(refresh, label, help, Modifier.padding(end = 12.dp))
        }
    }
}

@Composable
private fun AutoRefreshSwitch(refresh: PreviewAutoRefresh, label: String, help: String?, modifier: Modifier = Modifier) {
    val description = help?.let { "$label. $it" } ?: label
    Row(modifier.heightIn(min = 48.dp)
        .toggleable(refresh.on, role = Role.Switch, onValueChange = { refresh.on = it })
        .semantics { contentDescription = description },
        horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.padding(end = 8.dp), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        Switch(refresh.on, onCheckedChange = null, colors = coderSwitchColors())
    }
}

@Composable
private fun PreviewNotice(text: String, label: Int = R.string.chat_retry, action: (() -> Unit)? = null) {
    Column(Modifier.fillMaxSize().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center) {
        Text(text, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
        if (action != null) TextButton(onClick = action) { Text(stringResource(label)) }
    }
}

@Composable
private fun PreviewFrame(model: PreviewModel, phase: PreviewPhase.Frame, title: String) {
    if (!remember { previewsSupported() }) return PreviewNotice(stringResource(R.string.preview_unsupported))
    val place = LocalPanelPlace.current
    OneWindow(model.holder) {
        // All windows share the model, so only the one that has the page sets these.
        if (place?.full == true) DisposableEffect(model, place) {
            val smaller = { place.full = false }
            // Nobody should sign in to a page whose address is not on the screen.
            model.onSignIn = smaller
            model.onEscape = smaller
            onDispose {
                // The next window can be faster.
                if (model.onSignIn === smaller) model.onSignIn = null
                if (model.onEscape === smaller) model.onEscape = null
            }
        }
        val owner = remember(model) { Any() }
        val pickers = rememberPreviewPickers { (model.slot as? PreviewWebView)?.files }
        AndroidView(modifier = Modifier.fillMaxSize(),
            factory = { context ->
                val web = model.slot as? PreviewWebView ?: PreviewWebView(context, model).also { model.slot = it }
                web.attach(context, owner, pickers)
            },
            update = { (model.slot as? PreviewWebView)?.show(phase.address, model.mount, title) },
            onRelease = { (model.slot as? PreviewWebView)?.detach(owner) })
    }
}
