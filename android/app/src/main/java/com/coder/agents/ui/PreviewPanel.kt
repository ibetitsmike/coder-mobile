package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.coder.agents.R
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelPreviews
import com.coder.agents.conversation.PreviewModel
import com.coder.agents.conversation.PreviewPhase
import com.coder.agents.ui.theme.CoderTheme

// The panel's Preview tab (iOS PreviewPanelView). The frame is a slot, so the
// design harness can show the screen without a web view.
@Composable
internal fun PreviewPanel(previews: PanelPreviews, view: ConversationView,
    frame: @Composable (PreviewModel, PreviewPhase.Frame, String) -> Unit = { model, phase, title -> PreviewFrame(model, phase, title) }) {
    val tab = previews.active ?: return
    Column(Modifier.fillMaxSize()) {
        PanelCapsules(stringResource(R.string.panel_previews), previews.tabs.map { PanelCapsule(it.id, it.target.title) },
            tab.id, previews::select, previews::close)
        HorizontalDivider(color = CoderTheme.colors.borderDefault)
        val agent = view.workspace?.agents?.values?.firstOrNull { it.name == tab.target.agentName }
        if (agent?.connected != true) PreviewNotice(stringResource(R.string.preview_agent_disconnected))
        else key(tab.id) {
            val model = previews.model(tab)
            LaunchedEffect(model) { model.load() }
            PreviewHeader(model)
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            when (val phase = model.phase) {
                PreviewPhase.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CoderSpinner(24.dp, label = stringResource(R.string.preview_loading))
                }
                is PreviewPhase.Failed -> PreviewNotice(phase.message?.ifBlank { null } ?: stringResource(R.string.preview_load_failed), model::reload)
                is PreviewPhase.Frame -> frame(model, phase, tab.target.title)
            }
        }
    }
}

@Composable
private fun PreviewHeader(model: PreviewModel) {
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(model.host.orEmpty(), Modifier.weight(1f), style = CoderTheme.type.caption, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        IconButton(onClick = model::reload) {
            Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.preview_reload), Modifier.size(18.dp),
                tint = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
private fun PreviewNotice(text: String, retry: (() -> Unit)? = null) {
    Column(Modifier.fillMaxSize().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center) {
        Text(text, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center)
        if (retry != null) TextButton(onClick = retry) { Text(stringResource(R.string.chat_retry)) }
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
