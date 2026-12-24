package com.coder.agents.ui

import android.app.UiModeManager
import android.os.Build
import android.util.LruCache
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal val LocalInsideReceipt = staticCompositionLocalOf { false }

// Thread scoped. Compare the joined results too: a call can persist before its result does.
internal class ReceiptCache {
    private val entries = LruCache<String, Pair<ReceiptInput, Receipt>>(128)

    @Composable
    fun summary(row: TranscriptRow, transcript: Transcript, tools: Transcript.Tools): Receipt {
        val input = remember(row, tools) { row.receiptInput(tools, transcript.signals) }
        val cached = remember(this, row.key, input) { entries.get(row.key)?.takeIf { it.first == input }?.second }
        val summary by key(this, row.key) {
            produceState(cached, input) {
                val previous = value
                value = cached ?: withContext(Dispatchers.Default) { input.summarize(previous) }.also {
                    if (input.newest == null) entries.put(row.key, input to it)
                }
            }
        }
        return summary ?: Receipt(ReceiptShape.Header, emptyList())
    }
}

@Composable
internal fun Modifier.receiptRule(): Modifier {
    if (!LocalInsideReceipt.current) return this
    val color = CoderTheme.colors.borderDefault
    return drawBehind {
        val stroke = 1.dp.toPx()
        drawLine(color, Offset(0f, stroke / 2), Offset(size.width, stroke / 2), stroke)
    }
}

// One part of a card that can span several list items. Only the first and last part have corners.
@Composable
internal fun Modifier.receiptSurface(working: Boolean, top: Boolean, bottom: Boolean): Modifier {
    val colors = CoderTheme.colors
    val contrast = Build.VERSION.SDK_INT >= 34 && (LocalContext.current.getSystemService(UiModeManager::class.java)?.contrast ?: 0f) > 0f
    val outline = when {
        contrast -> colors.contentSecondary
        working -> colors.contentLink.copy(alpha = 0.5f)
        else -> null
    }
    val above = if (top) 12.dp else 0.dp
    val below = if (bottom) 12.dp else 0.dp
    return fillMaxWidth().clip(RoundedCornerShape(above, above, below, below)).background(colors.surfaceSecondary)
        .drawWithContent {
            drawContent()
            if (outline == null) return@drawWithContent
            // Reaches past an open edge, where the clip cuts it off.
            val radius = 12.dp.toPx()
            val stroke = 1.dp.toPx()
            val start = if (top) 0f else -radius
            val end = if (bottom) size.height else size.height + radius
            drawRoundRect(outline, Offset(stroke / 2, start + stroke / 2), Size(size.width - stroke, end - start - stroke),
                CornerRadius(radius - stroke / 2), Stroke(stroke))
        }
}

@Composable
internal fun ReceiptCard(item: ThreadItem.Row, receipt: Receipt, transcript: Transcript, tools: Transcript.Tools,
    live: MessageContent, servers: List<McpServer>, toggle: () -> Unit, modifier: Modifier) {
    val row = item.row
    val expanded = item.expanded
    Column(Modifier.receiptSurface(row.working, top = true, bottom = !item.joined)) {
        val lines = if (expanded) emptyList() else receipt.lines
        val labels = lines.map { it.label(transcript, tools, live) }
        val tally = if (expanded) emptyList() else receipt.tallyLabels()
        ReceiptButton(row, lines, labels, tally, receipt.failures > 0, !expanded && receipt.shape == ReceiptShape.Line,
            expanded, servers, toggle, modifier)
    }
}

@Composable
private fun ReceiptButton(row: TranscriptRow, lines: List<ReceiptLine>, labels: List<String>, tally: List<String>,
    failures: Boolean, single: Boolean, expanded: Boolean, servers: List<McpServer>, toggle: () -> Unit, modifier: Modifier) {
    val now = if (row.working) receiptNow() else 0L
    val header = row.receiptHeader(now)
    val state = stringResource(if (expanded) R.string.receipt_expanded else R.string.receipt_collapsed)
    val descriptions = lines.mapIndexed { index, line -> line.description(labels[index]) }
    val name = (listOfNotNull(header.spoken.takeUnless { single }) + descriptions + listOfNotNull(
        tally.takeIf { it.isNotEmpty() }?.joinToString(", "))).joinToString(". ", postfix = ".")
    // Only a new step changes the live region, not a clock tick, a step that ends or the wait for the next one.
    val activity = if (row.working) lines.lastOrNull { it.call != null }?.call?.tool?.id else null
    var previous by remember { mutableStateOf(activity) }
    val announce = previous != activity
    SideEffect { previous = activity }
    val interactions = remember { MutableInteractionSource() }
    val focused by interactions.collectIsFocusedAsState()
    val hovered by interactions.collectIsHoveredAsState()
    val colors = CoderTheme.colors
    val focusRing = if (focused) Modifier.border(2.dp, colors.contentLink, RoundedCornerShape(12.dp)) else Modifier
    BoxWithConstraints(modifier.fillMaxWidth().then(focusRing).onPreviewKeyEvent {
        if (it.key != Key.Spacebar) return@onPreviewKeyEvent false
        if (it.type == KeyEventType.KeyUp) toggle()
        true
    }.clickable(interactionSource = interactions, role = Role.Button, onClick = toggle).clearAndSetSemantics {
        contentDescription = name
        stateDescription = state
        if (announce) liveRegion = LiveRegionMode.Polite
    }.padding(horizontal = 12.dp)) {
        val title = buildAnnotatedString {
            withStyle(SpanStyle(color = colors.contentPrimary, fontWeight = FontWeight.Medium)) { append(header.title) }
            header.steps?.let { append(" · $it") }
        }
        val style = CoderTheme.type.bodySmall.copy(fontSize = 13.5.sp, fontFeatureSettings = "tnum")
        val inline = if (maxWidth >= 536.dp && tally.isNotEmpty()) {
            val measurer = rememberTextMeasurer()
            val width = measurer.measure(title, style).size.width +
                measurer.measure(tally.joinToString("  ·  "), CoderTheme.type.listSupporting).size.width
            with(LocalDensity.current) { width.toDp() + (if (failures) 76.dp else 60.dp) <= maxWidth }
        } else false
        val stacked = LocalDensity.current.fontScale > largeTextScale || maxWidth < 260.dp
        Column(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalArrangement = Arrangement.Center) {
            if (!single) Row(Modifier.fillMaxWidth().heightIn(min = 38.dp).padding(vertical = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (row.working) CoderSpinner(16.dp, colors.contentLink, label = null, periodMillis = 1100)
                else Icon(painterResource(R.drawable.ic_receipt_list), null, Modifier.size(16.dp), colors.contentSecondary)
                Text(title, Modifier.weight(1f), color = colors.contentSecondary, style = style)
                if (inline) ReceiptTally(tally, failures)
                Chevron(expanded)
            }
            lines.forEachIndexed { index, line ->
                if (!single) HorizontalDivider(color = colors.borderDefault)
                PickedLine(line, labels[index], servers, now, single, stacked, hovered)
            }
            if (!inline && tally.isNotEmpty()) {
                HorizontalDivider(color = colors.borderDefault)
                ReceiptTally(tally, failures)
            }
        }
    }
}

@Composable
internal fun Chevron(expanded: Boolean) {
    Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(14.dp).disclosure(expanded),
        CoderTheme.colors.contentSecondary)
}

@Composable
private fun ReceiptTally(labels: List<String>, failures: Boolean) {
    val colors = CoderTheme.colors
    FlowRow(Modifier.heightIn(min = 30.dp).padding(vertical = 5.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.Center) {
        labels.forEachIndexed { index, label ->
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                if (index > 0) Text("·", style = CoderTheme.type.caption, color = colors.contentSecondary)
                if (failures && index == labels.lastIndex) Icon(painterResource(R.drawable.ic_error), null,
                    Modifier.size(13.dp), colors.contentSecondary)
                Text(label, style = CoderTheme.type.listSupporting.copy(fontSize = 12.5.sp), color = colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun PickedLine(line: ReceiptLine, label: String, servers: List<McpServer>, now: Long, single: Boolean, stacked: Boolean,
    hovered: Boolean) {
    val colors = CoderTheme.colors
    val failed = line.failed && line.exitCode == null
    val duration = receiptDuration(line.startedAt?.let { now - it } ?: line.durationMs)
    Row(Modifier.fillMaxWidth().heightIn(min = 32.dp).padding(vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        val call = line.call
        if (call != null && !failed) ToolIcon(call.tool.name, line.running, servers.running(call.tool, call.result))
        else Icon(painterResource(if (failed) R.drawable.ic_error else R.drawable.ic_receipt_lightbulb), null, Modifier.size(16.dp), when {
            failed -> colors.contentDestructive
            line.running -> colors.contentLink
            else -> colors.contentSecondary
        })
        Column(Modifier.weight(1f)) {
            Text(label, Modifier.shimmer(line.running), style = CoderTheme.type.bodySmall.copy(fontSize = 13.5.sp),
                color = if (hovered) colors.contentPrimary else colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (stacked) LineDetails(line, duration)
        }
        if (!stacked) LineDetails(line, duration)
        if (single) Chevron(false)
    }
}

@Composable
internal fun ExitCode(code: Int) {
    val colors = CoderTheme.colors
    Text(stringResource(R.string.tool_exit_code, code), color = colors.badgeRedContent,
        style = CoderTheme.type.diff.copy(lineHeight = 18.sp),
        modifier = Modifier.background(colors.badgeRedSurface, RoundedCornerShape(4.dp)).padding(horizontal = 5.dp))
}

@Composable
private fun LineDetails(line: ReceiptLine, duration: String?) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.diff.copy(lineHeight = 18.sp)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), itemVerticalAlignment = Alignment.CenterVertically) {
        if (line.added > 0) Text("+${line.added}", style = style, color = colors.gitAdded)
        if (line.removed > 0) Text("−${line.removed}", style = style, color = colors.gitDeleted)
        line.exitCode?.let {
            ExitCode(it)
        }
        line.signalLabel()?.let {
            Icon(painterResource(R.drawable.ic_signal), null, Modifier.size(14.dp), colors.contentSecondary)
            Text(it, style = CoderTheme.type.caption, color = colors.contentSecondary)
        }
        if (line.policy) Icon(painterResource(R.drawable.ic_receipt_shield), null, Modifier.size(14.dp), colors.contentSecondary)
        line.countLabel()?.let { Text(it, style = CoderTheme.type.caption, color = colors.contentSecondary) }
        if (duration != null) Text(duration, style = style, color = colors.contentSecondary)
    }
}
