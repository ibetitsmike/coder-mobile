package com.coder.agents.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

internal val smallestCard = 96.dp
internal val chatHeader = 64.dp
private val sheetButtons = 64.dp

/** One line of text with the controls and the padding of the composer. */
internal fun Density.composerRoom() = 72.dp + maxOf(editorHeight, 23.sp.toDp() + 16.dp)

/**
 * What stands above the composer is measured first. While the user [writes] it leaves when
 * its [smallest] height and one line of text do not both fit. It stays composed, so an
 * answer that was begun is kept.
 */
internal fun Modifier.givesWay(writes: Boolean, smallest: Dp) = layout { content, constraints ->
    if (writes && constraints.hasBoundedHeight && constraints.maxHeight < (composerRoom() + smallest).roundToPx()) {
        return@layout layout(0, 0) {}
    }
    val placed = content.measure(constraints)
    layout(placed.width, placed.height) { placed.place(0, 0) }
}

/** A form in a sheet. The [buttons] leave while the keyboard is open and a field has no room. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SheetForm(buttons: @Composable () -> Unit, fields: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.imePadding()) {
        Column(Modifier.givesWay(WindowInsets.isImeVisible, sheetButtons)) { buttons() }
        fields()
    }
}
