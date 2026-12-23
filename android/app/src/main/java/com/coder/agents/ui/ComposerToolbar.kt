package com.coder.agents.ui

import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun ComposerToolbar(
    draft: ComposerDraft,
    voice: VoiceInput,
    context: ComposerContext,
    planning: Boolean,
    togglePlan: (() -> Unit)?,
    canSend: Boolean,
    sending: Boolean,
    onSend: (Boolean) -> Unit,
    menu: @Composable () -> Unit,
    model: @Composable () -> Unit,
    working: Boolean = false,
    interrupting: Boolean = false,
    editing: EditKind? = null,
    onStop: (() -> Unit)? = null,
    mcp: McpPicker? = null,
    voiceMode: (() -> Unit)? = null,
) {
    val colors = CoderTheme.colors
    val action = draft.actionSlot(working, editing, sending, voice.preview != null, voice.start != null, interrupting)
    val recording = action == ComposerAction.AcceptVoice
    if (action == ComposerAction.Mic && voice.error != null) {
        Text(stringResource(voice.error), Modifier.padding(horizontal = 12.dp).semantics { liveRegion = LiveRegionMode.Assertive },
            style = CoderTheme.type.caption, color = colors.contentDestructive)
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        menu()
        BoxWithConstraints(Modifier.weight(1f)) {
            val showPlan = planning && !recording
            val controlsWidth = (if (showPlan) 180.dp else 110.dp) * LocalDensity.current.fontScale
            val compact = maxWidth < controlsWidth + 96.dp
            val stacked = showPlan && maxWidth < controlsWidth + 48.dp
            if (mcp != null && !recording && !stacked && (mcp.active > 0 || maxWidth < wideComposer)) {
                McpToolbarRow(model, { PlanningChip(showPlan, togglePlan) }, { McpChip(mcp, it) }) { ContextMeter(context, it || compact) }
            } else Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (stacked) {
                    Column(Modifier.weight(1f)) {
                        model()
                        PlanningChip(true, togglePlan)
                    }
                } else Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f, fill = false)) { model() }
                    PlanningChip(showPlan, togglePlan)
                }
                if (!recording) ContextMeter(context, compact)
            }
        }
        if (recording) {
            Box(Modifier.size(8.dp).background(colors.contentDestructive, CircleShape))
            Text(stringResource(R.string.voice_listening), Modifier.padding(start = 6.dp), style = CoderTheme.type.caption,
                color = colors.contentSecondary, maxLines = 1)
            IconButton(onClick = voice.cancel) {
                Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.voice_cancel),
                    Modifier.size(20.dp), tint = colors.contentSecondary)
            }
        }
        val click = when (action) {
            ComposerAction.Mic -> voice.start
            ComposerAction.AcceptVoice -> voice.accept
            ComposerAction.Sending -> null
            ComposerAction.Stop -> onStop.takeUnless { interrupting }
            ComposerAction.Send -> if (canSend) ({ onSend(false) }) else null
        }
        ActionSlot(action, editing != null, interrupting, click,
            if (working && editing == null && action == ComposerAction.Send && canSend) onSend else null,
            voiceMode.takeIf { action == ComposerAction.Mic })
    }
}

// A wide composer keeps inactive servers in the plus menu (DECISIONS P14).
private val wideComposer = 560.dp

// When the row is short the meter's percentage moves under its track first,
// then the MCP chip shows fewer icons, then the chip leaves, then the model's name shortens (DECISIONS P14).
@Composable
private fun McpToolbarRow(model: @Composable () -> Unit, plan: @Composable () -> Unit, chip: @Composable (icons: Int) -> Unit,
    meter: @Composable (compact: Boolean) -> Unit) {
    Layout(listOf<@Composable () -> Unit>(model, plan, { meter(false) }, { meter(true) }) + listOf(3, 1, 0).map { { chip(it) } }, Modifier.fillMaxWidth()) { slots, constraints ->
        val (models, plans, wide, narrow) = slots
        fun List<Measurable>.width() = sumOf { it.maxIntrinsicWidth(Constraints.Infinity) }
        val free = constraints.maxWidth - models.width() - plans.width()
        val chips = slots.drop(4).firstOrNull { it.width() + narrow.width() <= free }.orEmpty()
        val meters = if (wide.width() + chips.width() <= free) wide else narrow
        val loose = Constraints(maxWidth = constraints.maxWidth)
        val end = meters.map { it.measure(loose) }
        val middle = (plans + chips).map { it.measure(loose) }
        val left = (constraints.maxWidth - (end + middle).sumOf { it.width }).coerceAtLeast(0)
        val start = models.map { it.measure(Constraints(maxWidth = left)) }
        val all = start + middle + end
        val height = all.maxOf { it.height }
        layout(constraints.maxWidth, height) {
            var x = 0
            for (item in start + middle) {
                item.placeRelative(x, (height - item.height) / 2)
                x += item.width
            }
            x = constraints.maxWidth
            for (item in end) {
                x -= item.width
                item.placeRelative(x, (height - item.height) / 2)
            }
        }
    }
}

@Composable
private fun McpChip(mcp: McpPicker, icons: Int) {
    val colors = CoderTheme.colors
    val label = if (mcp.active == 0) stringResource(R.string.composer_mcp_add)
        else pluralStringResource(R.plurals.composer_mcp_count, mcp.active, mcp.active)
    Row(Modifier.heightIn(min = 48.dp).clickable(role = Role.Button, onClick = mcp.open).padding(horizontal = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        if (icons == 0 || mcp.active == 0) Icon(painterResource(R.drawable.ic_plug), null, Modifier.size(16.dp), tint = colors.contentSecondary)
        else McpIconStack(mcp.servers, icons)
        Text(label, style = CoderTheme.type.listSupporting, color = colors.contentSecondary, maxLines = 1, softWrap = false)
    }
}

@Composable
private fun PlanningChip(visible: Boolean, togglePlan: (() -> Unit)?) {
    val colors = CoderTheme.colors
    AnimatedVisibility(visible,
        enter = fadeIn(tween(150)) + expandHorizontally(tween(150)),
        exit = fadeOut(tween(150)) + shrinkHorizontally(tween(150))) {
        val label = stringResource(R.string.composer_disable_plan)
        Box(Modifier.heightIn(min = 48.dp).clickable(enabled = togglePlan != null, role = Role.Button) { togglePlan?.invoke() }
            .clearAndSetSemantics { contentDescription = label }, contentAlignment = Alignment.Center) {
            Row(Modifier.background(colors.surfaceTertiary, CircleShape).heightIn(min = 28.dp).padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(painterResource(R.drawable.ic_queue_edit), null, Modifier.size(14.dp), tint = colors.contentSecondary)
                Text(stringResource(R.string.composer_planning), style = CoderTheme.type.label, maxLines = 1, color = colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun ActionSlot(action: ComposerAction, editing: Boolean, interrupting: Boolean,
    click: (() -> Unit)?, chooseLane: ((Boolean) -> Unit)?, voiceMode: (() -> Unit)?) {
    val colors = CoderTheme.colors
    val during = stringResource(R.string.composer_during)
    val after = stringResource(R.string.composer_after)
    val label = stringResource(when (action) {
        ComposerAction.Mic -> R.string.voice_input
        ComposerAction.AcceptVoice -> R.string.voice_accept
        ComposerAction.Sending -> R.string.composer_sending
        ComposerAction.Stop -> if (interrupting) R.string.composer_interrupting else R.string.composer_stop
        ComposerAction.Send -> if (editing) R.string.composer_save else R.string.composer_send
    })
    val speak = stringResource(R.string.voice_mode)
    var expanded by remember(chooseLane != null, voiceMode != null) { mutableStateOf(false) }
    Box {
        Box(Modifier.size(48.dp).clip(CircleShape).semantics {
            contentDescription = label
            if (action == ComposerAction.Sending || action == ComposerAction.Stop && interrupting) liveRegion = LiveRegionMode.Polite
            if (chooseLane != null) customActions = listOf(
                CustomAccessibilityAction(during) { chooseLane(false); true },
                CustomAccessibilityAction(after) { chooseLane(true); true },
            )
            if (voiceMode != null) customActions = listOf(CustomAccessibilityAction(speak) { voiceMode(); true })
        }.combinedClickable(enabled = click != null, role = Role.Button,
            onLongClick = if (chooseLane != null || voiceMode != null) ({ expanded = true }) else null,
            onClick = { click?.invoke() }), contentAlignment = Alignment.Center) {
            Crossfade(action, modifier = Modifier.size(36.dp).alpha(if (click == null && action != ComposerAction.Sending) 0.5f else 1f),
                animationSpec = tween(150)) { slot ->
                val mic = slot == ComposerAction.Mic
                Box(Modifier.fillMaxSize().background(if (mic) colors.surfaceTertiary else colors.surfaceInvert, CircleShape),
                    contentAlignment = Alignment.Center) {
                    when (slot) {
                        ComposerAction.Stop -> Box(Modifier.size(10.dp).background(colors.contentInvert, RoundedCornerShape(2.dp)))
                        ComposerAction.Sending -> CoderSpinner(18.dp, colors.contentInvert, label = null)
                        ComposerAction.Mic -> Icon(painterResource(R.drawable.ic_voice), null, Modifier.size(20.dp), colors.contentPrimary)
                        ComposerAction.AcceptVoice -> Icon(painterResource(R.drawable.ic_check), null, Modifier.size(20.dp), colors.contentInvert)
                        ComposerAction.Send -> Icon(painterResource(R.drawable.ic_up), null, Modifier.size(20.dp), colors.contentInvert)
                    }
                }
            }
        }
        if (expanded && voiceMode != null) AgentMenu(true, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(text = { Text(speak) }, leadingIcon = { Icon(painterResource(R.drawable.ic_waveform), null, Modifier.size(20.dp)) },
                onClick = { expanded = false; voiceMode() })
        }
        if (expanded && chooseLane != null) AgentMenu(true, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(text = { Text(during) }, onClick = { expanded = false; chooseLane(false) })
            DropdownMenuItem(text = { Text(after) }, onClick = { expanded = false; chooseLane(true) })
        }
    }
}
