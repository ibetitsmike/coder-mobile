package com.coder.agents.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.shownText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

@Composable
internal fun CodeViewport(
    whole: AnnotatedString,
    modifier: Modifier,
    language: String? = null,
    path: String? = null,
    incomplete: Boolean = false,
    copied: String? = null,
) {
    val source = remember(whole) { shownLength(whole, codeLimit).let { if (it < whole.length) whole.subSequence(0, it) else whole } }
    val displayedSource = remember(source) {
        val text = shownText(source.text)
        if (text === source.text) source else AnnotatedString(text, source.spanStyles, source.paragraphStyles)
    }
    val colors = CoderTheme.colors
    val dark = colors == CoderDarkPalette
    val engine = LocalMarkdownEngine.current
    val cache = LocalRenderCache.current?.code
    val styled = key(displayedSource, language, path, dark, engine, incomplete) {
        val cacheKey = remember { CodeKey(displayedSource.text, language, path, dark) }
        val cached = remember { cache?.get(cacheKey) }
        val content by produceState(cached ?: displayedSource) {
            if (cached != null || engine == null || language == "text" || language == "mermaid") return@produceState
            // Keep the new code visible immediately, but wait for a pause before highlighting an open fence.
            if (incomplete) delay(150)
            val tokens = engine.tokens(displayedSource.text, language, dark, path) ?: return@produceState
            val highlighted = withContext(Dispatchers.Default) { shikiTokens(displayedSource.text, tokens, colors) } ?: return@produceState
            if (!incomplete) cache?.put(cacheKey, highlighted)
            value = highlighted
        }
        content
    }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Column(modifier) {
            Box(Modifier.heightIn(max = 256.dp).verticalScroll(rememberScrollState())
                .horizontalScroll(rememberScrollState()).padding(12.dp)) {
                Text(styled, style = if (path == null) CoderTheme.type.code else CoderTheme.type.diff,
                    color = colors.contentPrimary, softWrap = false)
            }
            if (hidesText(whole, source.length)) RestTooLong(copied, Modifier.padding(horizontal = 12.dp, vertical = 8.dp))
        }
    }
}
