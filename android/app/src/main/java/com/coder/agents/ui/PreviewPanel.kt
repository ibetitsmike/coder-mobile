package com.coder.agents.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.webkit.WebViewFeature
import com.coder.agents.R
import com.coder.agents.auth.SessionExpired
import com.coder.agents.conversation.AppPreviewSignInResponse
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.ConversationView
import com.coder.agents.conversation.PanelPreviews
import com.coder.agents.conversation.PreviewModel
import com.coder.agents.conversation.PreviewPhase
import com.coder.agents.ui.theme.CoderTheme

// The "Preview" segment: a capsule per preview tab, then the active preview
// (RightPanel/PreviewPanel.tsx). Its web views live in the feed, so they
// survive tab switches and leaving the chat.
@Composable
internal fun PreviewPanel(feed: ConversationFeed, view: ConversationView, pane: Boolean, onExpired: () -> Unit) {
    val previews = feed.previews ?: return
    val tab = previews.active ?: return
    Column(Modifier.fillMaxSize()) {
        if (previews.tabs.isNotEmpty()) PreviewTabs(previews)
        HorizontalDivider(color = CoderTheme.colors.borderDefault)
        key(tab.id) {
            if (previews.agentConnected(tab)) {
                previews.model(tab)?.let { PreviewFrame(it, onExpired, Modifier.weight(1f)) }
            } else {
                Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.preview_agent_disconnected), style = CoderTheme.type.bodySmall,
                        color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 24.dp))
                }
            }
        }
    }
}

@Composable
private fun PreviewTabs(previews: PanelPreviews) {
    val tabs = previews.tabs
    val active = previews.active?.id
    val group = stringResource(R.string.panel_previews)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 4.dp)
        .semantics { contentDescription = group; collectionInfo = CollectionInfo(1, tabs.size) },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (tab in tabs) key(tab.id) {
            TerminalCapsule(tab.label, tab.id == active, { previews.select(tab.id) }, { previews.close(tab.id) })
        }
    }
}

// PreviewFrame: the preview's host and Reload over the framed preview, its
// loading state or its error.
@Composable
private fun PreviewFrame(model: PreviewModel, onExpired: () -> Unit, modifier: Modifier = Modifier) {
    LaunchedEffect(model) {
        try {
            model.load()
        } catch (e: SessionExpired) {
            onExpired()
        }
    }
    Column(modifier) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            val host = model.host
            if (host != null) Text(host, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentPrimary,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            else Box(Modifier.weight(1f))
            IconButton(onClick = model::reload) {
                Icon(painterResource(R.drawable.ic_git_refresh), stringResource(R.string.preview_reload))
            }
        }
        HorizontalDivider(color = CoderTheme.colors.borderDefault)
        when (val phase = model.phase) {
            PreviewPhase.Loading -> Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                CoderSpinner(24.dp, label = stringResource(R.string.preview_loading))
            }
            is PreviewPhase.Failed -> Column(Modifier.fillMaxWidth().padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(phase.message ?: stringResource(R.string.preview_load_failed), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
                TextButton(onClick = model::reload) { Text(stringResource(R.string.chat_retry)) }
            }
            is PreviewPhase.Frame -> PreviewWebView(model, phase.address, Modifier.weight(1f))
        }
    }
}

@Composable
private fun PreviewWebView(model: PreviewModel, address: AppPreviewSignInResponse, modifier: Modifier = Modifier) {
    val supported = remember {
        WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) &&
            WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
            WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
    }
    if (!supported) {
        Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text(stringResource(R.string.preview_unsupported), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentSecondary, textAlign = TextAlign.Center,
                modifier = Modifier.padding(horizontal = 24.dp))
        }
        return
    }
    // The kept web view outlives this composable; only its model releases it.
    val slot = remember(model) { KeptPreviewWebView().also { model.slot = it } }
    // A mount loads the frame again; a render process death needs a new
    // WebView, which the next mount builds.
    key(model.mount) {
        AndroidView(modifier = modifier.fillMaxWidth(),
            factory = { context -> slot.webView ?: slot.create(context, model) },
            update = { web -> slot.load(web, model, address) })
    }
}
