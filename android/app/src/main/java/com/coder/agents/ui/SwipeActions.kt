package com.coder.agents.ui

import androidx.compose.animation.core.animate
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.coder.agents.chats.ChatAction
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import kotlin.math.abs
import kotlin.math.roundToInt

private val buttonWidth = 80.dp
private val flingSpeed = 400.dp

// How far a row slides. Offsets are positive toward the end of the row. A side
// without actions has a width of 0, and only a full side slides past its buttons.
internal data class SwipeLimits(val row: Float, val leading: Float, val trailing: Float, val leadingFull: Boolean, val trailingFull: Boolean) {
    fun clamp(offset: Float) = offset.coerceIn(-(if (trailingFull) maxOf(row, trailing) else trailing), if (leadingFull) maxOf(row, leading) else leading)

    // Far enough to run the outer action on release.
    fun full(offset: Float) = if (offset > 0) leadingFull && offset >= fullAt(leading) else trailingFull && -offset >= fullAt(trailing)

    private fun fullAt(buttons: Float) = maxOf(row * 0.6f, buttons * 1.25f)

    fun rest(offset: Float, velocity: Float, fling: Float): Float {
        val buttons = if (offset > 0) leading else trailing
        val outward = if (offset > 0) velocity else -velocity
        val open = outward > fling || outward > -fling && abs(offset) > buttons / 2
        return if (!open) 0f else if (offset > 0) buttons else -buttons
    }
}

// The outer action of each side comes first. The row's accessibility actions offer the same.
@Composable
internal fun SwipeActions(open: Boolean, onOpen: (Boolean) -> Unit, leading: List<ChatAction>, trailing: List<ChatAction>,
    enabled: (ChatAction) -> Boolean, onAction: (ChatAction) -> Unit, content: @Composable () -> Unit) {
    if (leading.isEmpty() && trailing.isEmpty()) return content()
    val density = LocalDensity.current
    var width by remember { mutableIntStateOf(0) }
    var offset by remember { mutableFloatStateOf(0f) }
    val button = with(density) { buttonWidth.toPx() }
    val limits = SwipeLimits(width.toFloat(), button * leading.size, button * trailing.size,
        leading.firstOrNull()?.let(enabled) == true, trailing.firstOrNull()?.let(enabled) == true)
    val drag = rememberDraggableState { offset = limits.clamp(offset + it) }
    suspend fun settle(to: Float) = drag.drag { animate(offset, to) { value, _ -> offset = value } }
    // A row that leaves the list is no longer open.
    val close by rememberUpdatedState { if (open) onOpen(false) }
    DisposableEffect(Unit) { onDispose { close() } }
    LaunchedEffect(open) { if (!open && offset != 0f) settle(0f) }
    val full by remember(limits) { derivedStateOf { limits.full(offset) } }
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(full) { if (full) haptics.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate) }
    val side by remember { derivedStateOf { offset.compareTo(0f) } }
    val fling = with(density) { flingSpeed.toPx() }
    Box(Modifier.onSizeChanged { width = it.width }.clipToBounds().draggable(drag, Orientation.Horizontal,
        reverseDirection = LocalLayoutDirection.current == LayoutDirection.Rtl,
        onDragStarted = { onOpen(true) },
        onDragStopped = { velocity ->
            if (limits.full(offset)) {
                onAction(if (offset > 0) leading.first() else trailing.first())
                onOpen(false)
            } else {
                val rest = limits.rest(offset, velocity, fling)
                if (rest == 0f) onOpen(false)
                settle(rest)
            }
        })) {
        if (side != 0) Row(Modifier.matchParentSize().layout { measurable, constraints ->
            val shown = abs(offset).roundToInt()
            val placeable = measurable.measure(Constraints.fixed(shown, constraints.maxHeight))
            layout(constraints.maxWidth, constraints.maxHeight) {
                placeable.placeRelative(if (offset > 0) 0 else constraints.maxWidth - shown, 0)
            }
        }) {
            val actions = if (side > 0) leading else trailing.asReversed()
            val outer = if (side > 0) leading.first() else trailing.first()
            for (action in actions) if (!full || action == outer) {
                SwipeButton(action, enabled(action), Modifier.weight(1f)) {
                    onAction(action)
                    onOpen(false)
                }
            }
        }
        Box(Modifier.offset { IntOffset(offset.roundToInt(), 0) }) { content() }
    }
}

@Composable
private fun SwipeButton(action: ChatAction, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    val quiet = action == ChatAction.Pin || action == ChatAction.Unpin
    val tint = if (quiet) colors.contentPrimary else colors.contentInvert
    val label = action.label(0)
    val large = LocalDensity.current.fontScale > largeTextScale
    Box(modifier.fillMaxHeight().clipToBounds().background(if (quiet) colors.surfaceQuaternary else colors.contentLink)
        .clickable(enabled, role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Column(Modifier.requiredWidth(buttonWidth).alpha(if (enabled) 1f else 0.38f),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Icon(painterResource(action.icon), label.takeIf { large }, Modifier.size(20.dp), tint = tint)
            if (!large) Text(label, style = CoderTheme.type.caption, color = tint, textAlign = TextAlign.Center,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}
