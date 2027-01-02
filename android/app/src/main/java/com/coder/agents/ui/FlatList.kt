package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import com.coder.agents.ui.theme.CoderTheme

private val rowShape = RoundedCornerShape(12.dp)
internal val rowInset = 12.dp

/** From the edge of the page to the fill of a pressed or chosen row. Its content is [rowInset] further in. */
@Composable
internal fun rowMargin(): Dp = if (LocalWideHeader.current != null) 8.dp else 12.dp

/** A row of a flat list. It is opaque, so swipe actions stay hidden behind it. */
@Composable
internal fun Modifier.flatRow(chosen: Boolean): Modifier {
    val colors = CoderTheme.colors
    return clip(rowShape).background(if (chosen) colors.surfaceSecondary else colors.surfacePrimary)
}

@Composable
internal fun ListHeading(text: Int) {
    Text(stringResource(text).uppercase(),
        Modifier.padding(horizontal = rowMargin() + rowInset).padding(top = 20.dp, bottom = 4.dp).semantics { heading() },
        style = CoderTheme.type.label.copy(letterSpacing = 0.04.em), color = CoderTheme.colors.contentSecondary)
}

/** A row that still loads, with a symbol or a tile of [size]. */
@Composable
internal fun RowPlaceholder(size: Dp, margin: Dp = rowMargin()) {
    val fill = CoderTheme.colors.surfaceSecondary
    Row(Modifier.padding(horizontal = margin + rowInset).height(61.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(size).background(fill, RoundedCornerShape(6.dp)))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.fillMaxWidth(0.6f).height(14.dp).background(fill, RoundedCornerShape(4.dp)))
            Box(Modifier.fillMaxWidth(0.4f).height(10.dp).background(fill, RoundedCornerShape(4.dp)))
        }
    }
}
