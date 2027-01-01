package com.coder.agents.ui

import android.widget.Toast
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.roundToLong

internal enum class ContextTone { Normal, Warning, Critical }

internal fun contextTone(percent: Double?, threshold: Double?): ContextTone = when {
    percent == null -> ContextTone.Normal
    percent >= 95.0 -> ContextTone.Critical
    percent >= (threshold ?: 100.0) * 0.9 -> ContextTone.Warning
    else -> ContextTone.Normal
}

internal data class ComposerContext(
    val percent: Double?,
    val percentLabel: String,
    val compactionPercent: Double?,
    // The pinned context changed or has a problem.
    val attention: Color?,
    val description: String,
    val open: () -> Unit,
) {
    val color: Color @Composable get() = when (contextTone(percent, compactionPercent)) {
        ContextTone.Normal -> CoderTheme.colors.contentSecondary
        ContextTone.Warning -> CoderTheme.colors.contentWarning
        ContextTone.Critical -> CoderTheme.colors.contentDestructive
    }
}

/** How full the context is. The number is in the popover and the description (DECISIONS P45). */
@Composable
internal fun ContextMeter(usage: ComposerContext) {
    Box(
        Modifier.heightIn(min = 48.dp).clickable(role = Role.Button, onClick = usage.open)
            .clearAndSetSemantics { contentDescription = usage.description }.padding(horizontal = 4.dp),
        contentAlignment = Alignment.Center,
    ) {
        ContextTrack(usage, Modifier.width(40.dp), toolbar = true)
    }
}

@Composable
private fun ContextTrack(usage: ComposerContext, modifier: Modifier, toolbar: Boolean = false) {
    val colors = CoderTheme.colors
    val attention = usage.attention.takeIf { toolbar }
    val tone = if (attention == null || usage.color == colors.contentDestructive) usage.color else attention
    val fraction = ((usage.percent ?: 0.0) / 100).toFloat().coerceIn(0f, 1f)
    Box(modifier.height(8.dp).drawBehind {
        val radius = CornerRadius(2.dp.toPx())
        drawRoundRect(if (toolbar) colors.surfaceTertiary else colors.surfaceQuaternary, cornerRadius = radius)
        // A warning needs a fill to show, even with little or unknown usage.
        if (fraction > 0f || attention != null) {
            val width = (size.width * fraction).coerceAtLeast(4.dp.toPx()).coerceAtMost(size.width)
            drawRoundRect(tone, size = Size(width, size.height), cornerRadius = radius)
        }
        usage.compactionPercent?.let {
            val overhang = if (toolbar) 2.dp.toPx() else 0f
            drawRect(colors.contentPrimary,
                topLeft = Offset(size.width * (it / 100).toFloat() - 1.dp.toPx(), -overhang),
                size = Size(2.dp.toPx(), size.height + 2 * overhang))
        }
    })
}

@Composable
internal fun rememberComposerContext(
    view: ConversationView = ConversationView(), feed: ConversationFeed? = null, onManageServers: (() -> Unit)? = null,
): ComposerContext {
    val context = LocalContext.current
    LaunchedEffect(view.contextRefresh) {
        val message = when (view.contextRefresh) {
            ContextRefresh.Failed -> R.string.pinned_failed
            ContextRefresh.Done -> R.string.pinned_success
            else -> return@LaunchedEffect
        }
        Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        feed?.contextNotified()
    }
    val messages = view.history?.messages.orEmpty()
    val activeLimit = view.selectedModel?.contextLimit
    val usage = remember(messages, activeLimit) { messages.latestUsage(activeLimit) }
    val used = usage.used
    val limit = usage.limit?.takeIf { it > 0 }
    val percent = if (used != null && limit != null) used * 100.0 / limit else null
    val compaction = view.composer.catalog?.takeIf { percent != null }?.let {
        view.contextSettings?.resolve(it, view.record?.settings?.model, limit)
    }
    val pinned = view.record?.context
    val percentLabel = percent?.let { "${it.roundToLong()}%" } ?: stringResource(R.string.ring_unknown_percent)
    val issues = remember(pinned) { pinned?.resources?.any { it.status != "ok" } == true }
    val description = if (percent == null || used == null || limit == null) {
        stringResource(R.string.ring_unknown_description)
    } else {
        val locale = LocalConfiguration.current.locales[0]
        val numbers = remember(locale) { NumberFormat.getIntegerInstance(locale) }
        stringResource(if (usage.estimated) R.string.ring_description_estimated else R.string.ring_description,
            percentLabel, numbers.format(used), numbers.format(limit))
    }
    val statusNotes = listOfNotNull(
        if (pinned?.error != null) stringResource(R.string.ring_status_error) else null,
        if (pinned?.dirty == true) stringResource(R.string.ring_status_changed) else null,
        if (issues) stringResource(R.string.pinned_issues) else null,
    ).joinToString(" ")
    val name = when {
        statusNotes.isEmpty() -> description
        percent == null -> "$description. $statusNotes"
        else -> "$description $statusNotes"
    }
    var open by remember { mutableStateOf(false) }
    var settings by rememberSaveable { mutableStateOf(false) }
    if (settings && feed != null) CompactionDialog(feed) { settings = false }
    val attention = when {
        pinned?.error != null -> CoderTheme.colors.contentDestructive
        pinned?.dirty == true || issues -> CoderTheme.colors.contentWarning
        else -> null
    }
    val meter = ComposerContext(percent, percentLabel, compaction?.percent, attention, name) {
        feed?.forgetCompactionFailure()
        open = true
    }
    if (open) {
        Dialog(
            onDismissRequest = { open = false },
            properties = DialogProperties(usePlatformDefaultWidth = false),
        ) {
            RingPopover(usage, meter) {
                val setting = view.composer.catalog?.takeIf { view.owned && view.record?.archived == false }?.let {
                    view.contextSettings?.setting(it, view.record?.settings?.model, limit)
                }
                if (setting != null && feed != null) ContextCompaction(setting, view.compactionSave) { feed.saveCompaction(setting.model.id, it) }
                PinnedContextDetails(compaction.takeIf { setting == null || it?.unavailable == true }, pinned, view.contextRefresh, if (view.owned && feed != null) feed::refreshContext else null,
                    onManageServers = onManageServers?.let { manage -> { open = false; manage() } })
                if (view.owned && feed != null) ContextActions(view, onSettings = { open = false; settings = true }) {
                    open = false
                    feed.submit(it)
                }
            }
        }
    }
    return meter
}

@Composable
private fun RingPopover(
    usage: TokenUsage,
    meter: ComposerContext,
    details: @Composable () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val title = stringResource(R.string.ring_title)
    Surface(
        shape = RoundedCornerShape(8.dp),
        color = colors.surfaceRaised,
        border = BorderStroke(1.dp, colors.borderSecondary),
    ) {
        Column(
            Modifier
                .width(304.dp)
                .heightIn(max = 480.dp)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(top = 12.dp, bottom = 16.dp)
                .semantics { paneTitle = title },
        ) {
            Text(title, style = type.bodySmall, fontWeight = FontWeight.SemiBold, color = colors.contentPrimary)
            if (meter.percent != null && usage.used != null && usage.limit != null) {
                Row(
                    Modifier.fillMaxWidth().padding(top = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ContextTrack(meter, Modifier.weight(1f))
                    Text(
                        (if (usage.estimated) "~" else "") + meter.percentLabel,
                        style = type.caption,
                        color = meter.color,
                    )
                    Text(
                        "(${compactTokens(usage.used)}/${compactTokens(usage.limit)})",
                        style = type.caption,
                        color = colors.contentSecondary,
                    )
                }
                if (usage.estimated) {
                    Column(
                        Modifier.fillMaxWidth().padding(top = 8.dp)
                            .background(colors.surfaceSecondary, RoundedCornerShape(8.dp))
                            .border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            stringResource(R.string.ring_estimate_title),
                            style = type.caption,
                            fontWeight = FontWeight.Medium,
                            color = colors.contentSecondary,
                        )
                        Text(
                            stringResource(R.string.ring_estimate_body),
                            style = type.caption,
                            color = colors.contentSecondary,
                        )
                    }
                }
            } else if (usage.reported) {
                UnknownPanel(stringResource(R.string.ring_unavailable), null)
            } else {
                UnknownPanel(
                    stringResource(R.string.ring_not_reported_title),
                    stringResource(R.string.ring_not_reported_body),
                )
            }
            details()
        }
    }
}

@Composable
private fun UnknownPanel(title: String, body: String?) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(
        Modifier.fillMaxWidth().padding(top = 8.dp).drawBehind {
            val path = Path()
            path.addRoundRect(RoundRect(Rect(Offset.Zero, size), CornerRadius(8.dp.toPx())))
            drawPath(
                path,
                colors.borderDefault,
                style = Stroke(
                    1.dp.toPx(),
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 4.dp.toPx())),
                ),
            )
        }.padding(horizontal = 12.dp, vertical = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(title, style = type.caption, fontWeight = FontWeight.SemiBold, color = colors.contentPrimary, textAlign = TextAlign.Center)
        if (body != null) {
            Text(body, style = type.caption, color = colors.contentSecondary, textAlign = TextAlign.Center)
        }
    }
}

private fun compactTokens(value: Long): String {
    if (value >= 1_000_000L) return compactUnit(value / 1_000_000.0, "M")
    if (value >= 1_000L) return compactUnit(value / 1_000.0, "k")
    return value.toString()
}

private fun compactUnit(value: Double, suffix: String): String =
    String.format(Locale.ROOT, "%.1f", value).removeSuffix(".0") + suffix
