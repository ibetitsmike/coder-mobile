package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.BuildLogLine
import com.coder.agents.workspaces.LogStage
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable
internal fun StartupLog(agent: String, lines: List<BuildLogLine>) {
    val title = stringResource(R.string.ws_tool_agent_header)
    ToolLog(stringResource(R.string.ws_tool_agent_log), listOf(LogStage(title, null, lines)), agent)
}

@Composable
internal fun ToolLog(label: String, stages: List<LogStage>, agent: String? = null, viewportLines: Int = 6) {
    val list = rememberLazyListState()
    LaunchedEffect(list) {
        var follow = true
        snapshotFlow { list.isScrollInProgress to list.layoutInfo }.collect { (scrolling, layout) ->
            if (layout.totalItemsCount == 0) return@collect
            if (scrolling || !list.canScrollForward) follow = !list.canScrollForward
            else if (follow) list.requestScrollToItem(layout.totalItemsCount - 1)
        }
    }
    val style = CoderTheme.type.diff.copy(lineHeight = 20.sp)
    val colors = CoderTheme.colors
    val rowHeight = with(LocalDensity.current) { style.lineHeight.toDp() }
    val clock = remember { DateTimeFormatter.ofPattern("HH:mm:ss.SSS", Locale.ROOT).withZone(ZoneId.systemDefault()) }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), propagateMinConstraints = true) {
            LazyColumn(Modifier.heightIn(max = rowHeight * viewportLines + 1.dp).semantics { contentDescription = label }, state = list) {
                for (stage in stages) {
                    item {
                        val detail = agent ?: stage.seconds?.let { seconds ->
                            pluralStringResource(R.plurals.ws_tool_seconds, seconds.coerceIn(0, Int.MAX_VALUE.toLong()).toInt(), seconds)
                        }
                        Box(Modifier.heightIn(min = rowHeight), contentAlignment = Alignment.CenterStart) {
                            Text(listOfNotNull(stage.name, detail).joinToString("  "), softWrap = false,
                                color = colors.contentPrimary, style = style, fontWeight = FontWeight.SemiBold)
                        }
                    }
                    items(stage.lines) { line ->
                        val (surface, tint) = when (line.level) {
                            "warn" -> colors.badgeOrangeSurface to colors.contentWarning
                            "error" -> colors.badgeRedSurface to colors.contentDestructive
                            "debug" -> colors.badgeSkySurface to colors.badgeSkyContent
                            else -> colors.surfacePrimary to colors.contentSecondary
                        }
                        Row(Modifier.background(surface).heightIn(min = rowHeight), verticalAlignment = Alignment.CenterVertically) {
                            line.created?.let { Text(clock.format(it), Modifier.padding(end = 12.dp),
                                style = style, color = colors.contentSecondary, softWrap = false) }
                            SelectionContainer {
                                if (agent == null) Text(line.output, style = style, softWrap = false, color = tint)
                                else Text(startupOutput(line.output), style = style, softWrap = false, color = tint)
                            }
                        }
                    }
                }
                item { Spacer(Modifier.height(1.dp)) }
            }
        }
    }
}

private val ansiStyle = Regex("\u001B\\[([0-9;]*)m")

@Composable
internal fun startupOutput(output: String) = with(CoderTheme.colors) {
    val text = output.substringAfterLast('\r')
    buildAnnotatedString {
        var start = 0
        var style = SpanStyle()
        for (match in ansiStyle.findAll(text)) {
            withStyle(style) { append(text, start, match.range.first) }
            for (code in match.groupValues[1].split(';')) {
                style = when (code.toIntOrNull() ?: 0) {
                    0 -> SpanStyle()
                    1 -> style.copy(fontWeight = FontWeight.Bold)
                    22 -> style.copy(fontWeight = null)
                    31, 91 -> style.copy(color = contentDestructive)
                    32, 92 -> style.copy(color = contentSuccess)
                    33, 93 -> style.copy(color = contentWarning)
                    34, 36, 94, 96 -> style.copy(color = badgeSkyContent)
                    39 -> style.copy(color = Color.Unspecified)
                    else -> style
                }
            }
            start = match.range.last + 1
        }
        withStyle(style) { append(text, start, text.length) }
    }
}
