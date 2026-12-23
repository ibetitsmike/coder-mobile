package com.coder.agents.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onVisibilityChanged
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.Request

@Composable
internal fun MarkdownImage(source: String, alt: String) {
    val origin = LocalImageOrigin.current
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val forward = LocalPortForwardHost.current
    val message = LocalTranscriptMessage.current
    val consents = LocalImageConsent.current
    val inline = remember(source) { inlineMarkdownImage(source) }
    val remote = remember(origin, source, forward) { origin?.let { remoteImageSource(source, it, forward) } }
    key(message, origin, source, remote) {
        val durable = remember { imageConsent(message, source, origin, remote) }
        var localApproval by remember { mutableStateOf(false) }
        val approved = if (durable != null && consents != null) durable in consents else localApproval
        when {
            inline == null && remote == null -> {
                val label = if (alt.isEmpty()) stringResource(R.string.markdown_image_blocked)
                    else stringResource(R.string.markdown_image_blocked_alt, alt)
                Text(label, style = type.caption, color = colors.contentSecondary)
            }
            remote != null && remote.external && !approved -> {
                val host = remote.url.host
                val description = stringResource(R.string.markdown_image_load_from, host)
                OutlinedButton(onClick = {
                    if (durable != null && consents != null) consents.add(durable) else localApproval = true
                }, modifier = Modifier.semantics { contentDescription = description }) {
                    val label = if (alt.isEmpty()) stringResource(R.string.markdown_image_external_from, host)
                        else stringResource(R.string.markdown_image_external_alt, alt, host)
                    Text(label, Modifier.weight(1f, fill = false), style = type.caption, color = colors.contentSecondary)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.markdown_image_load), style = type.label, color = colors.contentLink)
                }
            }
            else -> ImagePreview(inline, remote?.request(approved), remote?.url?.toString() ?: source, alt)
        }
    }
}

@Composable
private fun ImagePreview(inline: ChatAttachment?, request: Request?, cacheKey: String, alt: String) {
    val cache = LocalRenderCache.current?.images
    val cached = remember { cache?.get(cacheKey) }
    var appeared by remember { mutableStateOf(cached != null) }
    Box(Modifier.heightIn(min = 48.dp).onVisibilityChanged { if (it) appeared = true }, contentAlignment = Alignment.Center) {
        if (!appeared) {
            Spacer(Modifier.size(48.dp))
            return@Box
        }
        var loaded by remember { mutableStateOf(false) }
        val bitmap by produceState(cached) {
            if (cached != null) return@produceState
            value = loadPreview(request, chatFileLimit, 512, inline)?.also { cache?.put(cacheKey, it) }
            loaded = true
        }
        val image = bitmap
        when {
            image != null -> Image(image, alt.ifEmpty { null }, Modifier.fillMaxWidth())
            loaded -> Text(stringResource(R.string.attach_image_failed), style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentDestructive)
            else -> CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
        }
    }
}
