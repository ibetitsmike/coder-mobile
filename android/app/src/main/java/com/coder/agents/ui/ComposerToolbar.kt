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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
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
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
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
            if (working && editing == null && action == ComposerAction.Send && canSend) onSend else null)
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
    click: (() -> Unit)?, chooseLane: ((Boolean) -> Unit)?) {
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
    var expanded by remember(chooseLane != null) { mutableStateOf(false) }
    Box {
        Box(Modifier.size(48.dp).clip(CircleShape).semantics {
            contentDescription = label
            if (action == ComposerAction.Sending || action == ComposerAction.Stop && interrupting) liveRegion = LiveRegionMode.Polite
            if (chooseLane != null) customActions = listOf(
                CustomAccessibilityAction(during) { chooseLane(false); true },
                CustomAccessibilityAction(after) { chooseLane(true); true },
            )
        }.combinedClickable(enabled = click != null, role = Role.Button,
            onLongClick = if (chooseLane != null) ({ expanded = true }) else null,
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
        if (expanded && chooseLane != null) AgentMenu(true, onDismissRequest = { expanded = false }) {
            DropdownMenuItem(text = { Text(during) }, onClick = { expanded = false; chooseLane(false) })
            DropdownMenuItem(text = { Text(after) }, onClick = { expanded = false; chooseLane(true) })
        }
    }
}
