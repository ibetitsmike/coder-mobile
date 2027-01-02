package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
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
@Composable
internal fun PreviewPanel(previews: PanelPreviews, view: ConversationView, pane: Boolean = false,
    frame: @Composable (PreviewModel, PreviewPhase.Frame, String) -> Unit = { model, phase, title -> PreviewFrame(model, phase, title) }) {
    val tab = previews.active ?: return
    Column(Modifier.fillMaxSize()) {
        val items = previews.tabs.map { PanelCapsule(it.id, it.target.title) }
        if (pane) PanelPages(stringResource(R.string.panel_previews), R.drawable.ic_receipt_globe, tab.target.title, items, tab.id,
            previews::select, previews::close)
        else {
            PanelCapsules(stringResource(R.string.panel_previews), items, tab.id, previews::select, previews::close)
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
        }
        val agent = view.workspace?.agents?.values?.firstOrNull { it.name == tab.target.agentName }
        if (tab.waiting) PreviewNotice(stringResource(R.string.preview_waiting), R.string.preview_open) { previews.select(tab.id) }
        else if (agent?.connected != true) PreviewNotice(stringResource(R.string.preview_agent_disconnected))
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
            PreviewHeader(model, refresh)
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            when (val phase = model.phase) {
                PreviewPhase.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CoderSpinner(24.dp, label = stringResource(R.string.preview_loading))
                }
                is PreviewPhase.Failed -> PreviewNotice(phase.message?.ifBlank { null } ?: stringResource(R.string.preview_load_failed), action = model::reload)
                is PreviewPhase.Frame -> frame(model, phase, tab.target.title)
            }
        }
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
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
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
    OneWindow(model.holder) {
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
