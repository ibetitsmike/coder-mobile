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
internal fun UserBubble(text: String, editing: Boolean) {
    val colors = CoderTheme.colors
    val fill = if (colors == CoderDarkPalette) colors.surfaceTertiary else colors.surfaceSecondary
    val shape = RoundedCornerShape(8.dp)
    val outline = if (editing) Modifier.border(1.dp, colors.contentWarning, shape) else Modifier
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
        MessageMarkdown(text, Modifier.fillMaxWidth(0.84f).wrapContentWidth(Alignment.End)
            .then(outline).background(fill, shape).padding(horizontal = 14.dp, vertical = 10.dp),
            style = CoderTheme.type.prose.copy(lineHeight = 22.4.sp))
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
    Column {
        val toggle = if (hasBody) Modifier.toggleable(value = expanded, role = Role.Button, onValueChange = { manual = it })
            else Modifier
        Row(
            Modifier.fillMaxWidth().then(toggle).heightIn(min = if (hasBody) 48.dp else 32.dp).padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (hasBody) Icon(
                painterResource(R.drawable.ic_conversation_chevron),
                contentDescription = null,
                modifier = Modifier.size(16.dp).disclosure(expanded),
                tint = colors.contentSecondary,
            )
            Text(
                title,
                style = CoderTheme.type.bodySmall,
                color = colors.contentSecondary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = if (hasBody) 6.dp else 0.dp).then(
                    if (label != null) Modifier.clearAndSetSemantics { contentDescription = label } else Modifier,
                ),
            )
        }
        if (expanded && hasBody) {
            val body = Modifier.padding(start = 26.dp, top = 4.dp)
            val modifier = if (disclosure == ThinkingDisclosure.Preview) {
                val scroll = rememberScrollState()
                LaunchedEffect(display.body.length) { scroll.scrollTo(0) }
                body.heightIn(max = 96.dp).verticalScroll(scroll, reverseScrolling = true)
            } else body
            MessageMarkdown(display.body, modifier, secondary = true, streaming = streaming, smooth = false)
        }
    }
}
