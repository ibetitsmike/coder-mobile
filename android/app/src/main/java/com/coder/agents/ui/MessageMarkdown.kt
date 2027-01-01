package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl

internal val LocalPortForwardHost = compositionLocalOf<PortForwardHost?> { null }
// The last code block of a message that is cut does not hold all of its code.
private val LocalCutMessage = compositionLocalOf { false }
internal val LocalKnownDeploymentHosts = compositionLocalOf<Set<String>> { emptySet() }

@Composable
internal fun KnownDeployments(accounts: List<Account>, content: @Composable () -> Unit) {
    val known = remember(accounts) {
        accounts.mapTo(mutableSetOf()) { it.origin.host }
    }
    CompositionLocalProvider(LocalKnownDeploymentHosts provides known, content = content)
}

// Longer messages parse in the background.
private const val immediateLimit = 16 * 1024

/** `copied` is the text of the copy button that belongs to this message. */
@Composable
internal fun MessageMarkdown(
    source: String,
    modifier: Modifier = Modifier,
    secondary: Boolean = false,
    streaming: Boolean = false,
    smooth: Boolean = true,
    preserveBreaks: Boolean = false,
    style: TextStyle = if (secondary) CoderTheme.type.bodySmall.copy(textDirection = TextDirection.Content) else CoderTheme.type.prose,
    copied: String? = null,
) {
    val text = remember(source) { source.take(shownLength(source, messageLimit)) }
    val cut = remember(source) { hidesText(source, text.length) }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val host = LocalPortForwardHost.current
    val known = LocalKnownDeploymentHosts.current
    val question = LocalLinkQuestion.current
    val ask = remember(question) { { url: HttpUrl -> question?.url = url } }
    val engine = if (streaming) LocalMarkdownEngine.current else null
    val code = SpanStyle(fontFamily = type.mono.fontFamily, background = colors.surfaceSecondary, fontSize = 0.9.em)
    // Raw text first and the layout later would change the height while the list scrolls.
    val rendered = if (!streaming && text.length <= immediateLimit) remember(text, code, colors, host, preserveBreaks, ask, known) {
        formatMarkdown(text, code, colors.contentLink, host, preserveBreaks = preserveBreaks, ask = ask, known = known)
    } else key(host) {
        val initial = if (streaming) emptyList() else listOf(MarkdownBlock.Section(AnnotatedString(text)))
        val stream = if (streaming) remember(code, colors, preserveBreaks, engine, ask, known) {
            MarkdownStream(code, colors.contentLink, host, preserveBreaks, ask, known)
        } else null
        rememberRenderedText(text, streaming, initial, colors, engine, preserveBreaks, ask, known, smooth = smooth) { source ->
            stream?.render(source) { part, finished -> engine?.repair(part, finished) ?: part } ?: withContext(Dispatchers.Default) {
                formatMarkdown(source, code, colors.contentLink, host, preserveBreaks = preserveBreaks, ask = ask, known = known)
            }
        }.value
    }
    SelectionContainer {
        CompositionLocalProvider(LocalCutMessage provides cut) {
            MarkdownBlocks(rendered, style, if (secondary) colors.contentSecondary else colors.contentPrimary, modifier) {
                if (cut) RestTooLong(copied)
            }
        }
    }
}

@Composable
private fun MarkdownBlocks(blocks: List<MarkdownBlock>, style: TextStyle, color: Color, modifier: Modifier = Modifier,
    after: @Composable () -> Unit = {}) {
    val colors = CoderTheme.colors
    Column(modifier, verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (block in blocks) when (block) {
            is MarkdownBlock.Section -> MarkdownSection(block, style, color)
            is MarkdownBlock.Items -> MarkdownList(block, style, color)
            is MarkdownBlock.Quote -> {
                val bar = colors.borderDefault
                MarkdownBlocks(block.blocks, style, colors.contentSecondary, Modifier.fillMaxWidth().drawBehind {
                    val width = 3.dp.toPx()
                    val x = if (layoutDirection == LayoutDirection.Ltr) 0f else size.width - width
                    drawRect(bar, Offset(x, 0f), Size(width, size.height))
                }.padding(start = 15.dp))
            }
            is MarkdownBlock.Table -> MarkdownTable(block, style, color)
            MarkdownBlock.Rule -> HorizontalDivider(Modifier.padding(vertical = 4.dp), color = colors.borderDefault)
        }
        after()
    }
}

@Composable
internal fun MarkdownSection(section: MarkdownBlock.Section, style: TextStyle, color: Color, modifier: Modifier = Modifier) {
    // Compose does not make a text with links a stop of its own, and TalkBack would read it before the rest of the message.
    val oneStop = if (section.text.hasLinkAnnotations(0, section.text.length)) Modifier.semantics(mergeDescendants = true) {} else Modifier
    when {
        section.image != null -> Box(modifier) { MarkdownImage(section.image, section.text.text) }
        section.language == "mermaid" -> DiagramPreview(section.text.text, section.incomplete) {
            CodeBlock(section.text, section.language)
        }
        section.language != null -> CodeBlock(section.text, section.language, section.incomplete)
        section.heading == 0 -> Text(section.text, modifier.then(oneStop), style = style, color = color)
        else -> {
            val scale = when (section.heading) { 1 -> 1.3f; 2 -> 1.18f; 3 -> 1.08f; else -> 1f }
            Text(section.text, modifier.then(oneStop).padding(top = if (section.heading <= 2) 4.dp else 0.dp).semantics { heading() },
                style = style.copy(fontSize = style.fontSize * scale, lineHeight = style.lineHeight * scale,
                    fontWeight = FontWeight.SemiBold), color = color)
        }
    }
}

// TalkBack can read the marker with the text.
private val MarkdownBlock.Item.isOneText get() = (blocks.singleOrNull() as? MarkdownBlock.Section)
    ?.let { it.image == null && it.language == null && !it.text.hasLinkAnnotations(0, it.text.length) } == true

@Composable
private fun MarkdownList(list: MarkdownBlock.Items, style: TextStyle, color: Color) {
    val colors = CoderTheme.colors
    val line = with(LocalDensity.current) { style.lineHeight.toDp() }
    // Reserve the widest number so the text of every item starts at the same edge.
    val widest = list.items.maxOf { it.marker.length }
    val gutter = with(LocalDensity.current) { (style.fontSize * (0.6f * widest - 0.3f)).toDp() }.coerceAtLeast(16.dp)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (item in list.items) Row(if (item.isOneText) Modifier.semantics(mergeDescendants = true) {} else Modifier,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (item.checked == null) {
                Text(item.marker, Modifier.widthIn(min = gutter), style = style, color = colors.contentSecondary,
                    textAlign = TextAlign.End, softWrap = false)
            } else Box(Modifier.width(gutter).height(line), contentAlignment = Alignment.Center) {
                Checkbox(item.checked, onCheckedChange = null, Modifier.requiredSize(20.dp),
                    colors = CheckboxDefaults.colors(checkedColor = colors.contentLink, uncheckedColor = colors.borderControl))
            }
            MarkdownBlocks(item.blocks, style, color, Modifier.weight(1f))
        }
    }
}

@Composable
private fun CodeBlock(content: AnnotatedString, language: String, incomplete: Boolean = false) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(8.dp)
    Row(Modifier.fillMaxWidth().background(colors.surfacePrimary, shape).border(1.dp, colors.borderDefault, shape)) {
        CodeViewport(content, Modifier.weight(1f), language = language, incomplete = incomplete,
            copied = content.text.takeUnless { LocalCutMessage.current })
        CopyButton(content.text, stringResource(R.string.markdown_copy_code))
    }
}
