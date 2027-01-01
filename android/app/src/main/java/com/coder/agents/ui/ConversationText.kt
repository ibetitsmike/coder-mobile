package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.conversation.DisplayPreferences
import com.coder.agents.conversation.ThinkingTitle
import com.coder.agents.conversation.thinkingTitle
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.CoderDarkPalette
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun UserBubble(text: String, editing: Boolean, copied: String? = null) {
    val colors = CoderTheme.colors
    val fill = if (colors == CoderDarkPalette) colors.surfaceTertiary else colors.surfaceSecondary
    val shape = RoundedCornerShape(8.dp)
    val outline = if (editing) Modifier.border(1.dp, colors.contentWarning, shape) else Modifier
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
        MessageMarkdown(text, Modifier.fillMaxWidth(0.84f).wrapContentWidth(Alignment.End)
            .then(outline).background(fill, shape).padding(horizontal = 14.dp, vertical = 10.dp),
            preserveBreaks = true, style = CoderTheme.type.prose.copy(lineHeight = 22.4.sp), copied = copied)
    }
}

internal enum class ThinkingDisclosure { Collapsed, Preview, Expanded }

private fun thinkingAutomatic(mode: String) =
    mode != DisplayPreferences.Expanded && mode != DisplayPreferences.Collapsed

internal fun thinkingDisclosure(mode: String, streaming: Boolean, manual: Boolean?): ThinkingDisclosure {
    val expanded = manual ?: (mode == DisplayPreferences.Expanded || (thinkingAutomatic(mode) && streaming))
    return when {
        mode == DisplayPreferences.Preview && streaming && manual == null -> ThinkingDisclosure.Preview
        expanded -> ThinkingDisclosure.Expanded
        else -> ThinkingDisclosure.Collapsed
    }
}

@Composable
internal fun ThinkingBlock(text: String, mode: String, streaming: Boolean) {
    val colors = CoderTheme.colors
    val display by rememberRenderedText(text, streaming, ThinkingTitle("")) { visible ->
        withContext(Dispatchers.Default) { thinkingTitle(visible, streaming) }
    }
    val automatic = thinkingAutomatic(mode)
    var manual by rememberSaveable(automatic && streaming) { mutableStateOf<Boolean?>(null) }
    val disclosure = thinkingDisclosure(mode, streaming, manual)
    val expanded = disclosure != ThinkingDisclosure.Collapsed
    val hasBody = display.hasBody
    val title = display.heading?.let { stringResource(R.string.thinking_about, it) }
        ?: display.preview ?: stringResource(R.string.thinking)
    val label = display.preview?.let { stringResource(R.string.thinking_preview, it) }
    val recessed = LocalInsideReceipt.current
    Column {
        val toggle = if (hasBody) Modifier.toggleable(value = expanded, role = Role.Button, onValueChange = { manual = it })
            else Modifier
        Row(
            Modifier.fillMaxWidth().receiptRule().then(toggle)
                .heightIn(min = if (recessed) 44.dp else if (hasBody) 48.dp else 32.dp)
                .padding(horizontal = if (recessed) 0.dp else 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (recessed) Icon(painterResource(R.drawable.ic_receipt_lightbulb), null, Modifier.size(16.dp),
                tint = if (streaming) colors.contentLink else colors.contentSecondary)
            else if (hasBody) Icon(
                painterResource(R.drawable.ic_conversation_chevron),
                contentDescription = null,
                modifier = Modifier.size(16.dp).disclosure(expanded),
                tint = colors.contentSecondary,
            )
            Text(
                title,
                style = if (recessed) CoderTheme.type.bodySmall.copy(fontSize = 13.5.sp) else CoderTheme.type.bodySmall,
                color = colors.contentSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).padding(start = if (recessed) 8.dp else if (hasBody) 6.dp else 0.dp).then(
                    if (label != null) Modifier.clearAndSetSemantics { contentDescription = label } else Modifier,
                ),
            )
            if (recessed && hasBody) Chevron(expanded)
        }
        if (expanded && hasBody) {
            val body = Modifier.padding(start = if (recessed) 24.dp else 26.dp, top = 4.dp, bottom = if (recessed) 10.dp else 0.dp)
            val modifier = if (disclosure == ThinkingDisclosure.Preview) {
                val scroll = rememberScrollState()
                LaunchedEffect(display.body.length) { scroll.scrollTo(0) }
                body.heightIn(max = 96.dp).verticalScroll(scroll, reverseScrolling = true)
            } else body
            MessageMarkdown(display.body, modifier, secondary = true, streaming = streaming, smooth = false)
        }
    }
}
