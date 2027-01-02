package com.coder.agents.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.LocalSaveableStateRegistry
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.coder.agents.ui.theme.CoderTheme

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AgentSheet(
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    skipPartiallyExpanded: Boolean = true,
    // False keeps the sheet open on a swipe, a scrim tap or Back.
    canHide: () -> Boolean = { true },
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = CoderTheme.colors
    val currentCanHide by rememberUpdatedState(canHide)
    val registry = LocalSaveableStateRegistry.current
    ModalBottomSheet(
        // Back reports a dismissal even when the state refused to hide.
        onDismissRequest = { if (currentCanHide()) onDismissRequest() },
        modifier = modifier,
        sheetState = rememberBottomSheetState(SheetValue.Hidden,
            enabledValues = if (skipPartiallyExpanded) setOf(SheetValue.Hidden, SheetValue.Expanded) else SheetValue.entries.toSet(),
            confirmValueChange = { it != SheetValue.Hidden || currentCanHide() }),
        containerColor = colors.surfaceRaised,
        tonalElevation = 0.dp,
        scrimColor = colors.overlay,
        shape = RoundedCornerShape(topStart = 16.dp, topEnd = 16.dp),
        dragHandle = {
            Box(contentAlignment = Alignment.TopCenter) {
                HorizontalDivider(color = colors.borderSecondary)
                BottomSheetDefaults.DragHandle(color = colors.surfaceQuaternary)
            }
        },
        // The sheet's window has a registry of its own, which the app lock would throw away with the sheet.
        content = { CompositionLocalProvider(LocalSaveableStateRegistry provides registry) { content() } },
    )
}
