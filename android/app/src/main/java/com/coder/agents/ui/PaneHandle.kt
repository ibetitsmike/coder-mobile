package com.coder.agents.ui

import android.content.Context
import android.content.SharedPreferences
import android.view.PointerIcon as AndroidPointerIcon
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import com.coder.agents.R
import com.coder.agents.conversation.PreviewAutoRefresh
import com.coder.agents.ui.theme.CoderTheme

private val handleStep = 20.dp

/** [reload] is null while the preview cannot load. */
internal class FullPreview(val smaller: () -> Unit, val refresh: PreviewAutoRefresh, val reload: (() -> Unit)?)

/** The first pane's width the user chose for each pair: list and chat, or chat and panel. Belongs to the device. */
internal class PaneWidths(private val prefs: SharedPreferences? = null, account: String = "") {
    private val hiddenKey = "listHidden:$account"

    private var list by mutableStateOf(load("list"))
    private var chat by mutableStateOf(load("chat"))

    /** Whether an open chat takes the list's place too. Belongs to the account. */
    var listHidden by mutableStateOf(prefs?.getBoolean(hiddenKey, false) == true)
        private set

    fun toggleList() {
        listHidden = !listHidden
        prefs?.edit { putBoolean(hiddenKey, listHidden) }
    }

    /** Whether the list stays beside a chat with its panel. The window decides it. */
    var keepsList = false

    /** Whether the panel has full size, so that it covers the list and the chat. */
    var panelFull by mutableStateOf(false)

    /** The preview that has full size. Its buttons are in the column at the end. */
    var fullPreview by mutableStateOf<FullPreview?>(null)

    /** Whether the places and the figure show at the side. Belongs to the device. */
    var railOpen by mutableStateOf(prefs?.getBoolean("railOpen", true) != false)
        private set

    fun toggleRail() {
        railOpen = !railOpen
        prefs?.edit { putBoolean("railOpen", railOpen) }
    }

    operator fun get(panel: Boolean): Dp? = if (panel) chat else list
    operator fun set(panel: Boolean, width: Dp?) { if (panel) chat = width else list = width }

    fun save() {
        prefs?.edit {
            for ((key, width) in listOf("list" to list, "chat" to chat)) {
                if (width == null) remove(key) else putFloat(key, width.value)
            }
        }
    }

    private fun load(key: String) = prefs?.getFloat(key, 0f)?.takeIf { it > 0 }?.dp
}

internal fun Context.panePreferences(): SharedPreferences = getSharedPreferences("panes", Context.MODE_PRIVATE)

internal val LocalPaneWidths = staticCompositionLocalOf { PaneWidths() }

/** Resizes the panes on its sides. [resize] gets null to go back to the default width. */
@Composable
internal fun PaneHandle(width: Dp, range: ClosedRange<Dp>, resize: (Dp?) -> Unit, save: () -> Unit, modifier: Modifier = Modifier) {
    val density = LocalDensity.current
    val current by rememberUpdatedState(width)
    val limits by rememberUpdatedState(range)
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val source = remember { MutableInteractionSource() }
    val hovered by source.collectIsHoveredAsState()
    val focused by source.collectIsFocusedAsState()
    val dragged by source.collectIsDraggedAsState()
    val label = stringResource(R.string.pane_resize)
    val resetLabel = stringResource(R.string.pane_reset)
    fun choose(next: Dp?) {
        resize(next?.coerceIn(limits))
        save()
    }
    // The gesture detector keeps its first callback, while the panes on the sides can change.
    val reset by rememberUpdatedState { choose(null) }
    // Follows the finger from where the drag began, also after it went past a limit.
    var target by remember { mutableStateOf(width) }
    val drag = rememberDraggableState { delta ->
        target += with(density) { delta.toDp() }
        resize(target.coerceIn(limits))
    }
    Box(modifier.size(48.dp, 72.dp)
        .pointerHoverIcon(PointerIcon(AndroidPointerIcon.TYPE_HORIZONTAL_DOUBLE_ARROW))
        .hoverable(source)
        .pointerInput(Unit) { detectTapGestures(onDoubleTap = { reset() }) }
        .draggable(drag, Orientation.Horizontal, interactionSource = source, reverseDirection = rtl,
            onDragStarted = { target = current }, onDragStopped = { save() })
        .onKeyEvent { event ->
            val step = when (event.key) {
                Key.DirectionRight -> if (rtl) -handleStep else handleStep
                Key.DirectionLeft -> if (rtl) handleStep else -handleStep
                else -> return@onKeyEvent false
            }
            if (event.type == KeyEventType.KeyDown) choose(current + step)
            true
        }
        .focusable(interactionSource = source)
        .semantics {
            contentDescription = label
            progressBarRangeInfo = ProgressBarRangeInfo(width.value, range.start.value..range.endInclusive.value)
            setProgress { choose(it.dp); true }
            customActions = listOf(CustomAccessibilityAction(resetLabel) { choose(null); true })
        }, contentAlignment = Alignment.Center) {
        val colors = CoderTheme.colors
        Box(Modifier.size(4.dp, 42.dp)
            .background(if (hovered || focused || dragged) colors.contentPrimary else colors.contentSecondary, CircleShape))
    }
}
