package com.coder.agents.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme

private val railGap = 14.dp
private val railButton = 52.dp
private val railTarget = 48.dp
private val placeIcon = 32.dp
private val placeGap = 4.dp
// The figure is wider while it still lies down, up to 75.2 dp.
private val figureWidth = 76.dp
private val figureHeight = 72.dp

/** The figure is the first to go in a low window. After that the places scroll. */
internal fun railShowsFigure(height: Dp, places: Int, labelHeight: Dp, search: Boolean): Boolean {
    val buttons = railTarget + railGap + railButton + if (search) railGap + railTarget else 0.dp
    return height >= buttons + (railGap + placeIcon + placeGap + labelHeight) * places + railGap + figureHeight
}

/** The bar of a wide window: the picture, New chat, search, the places, and the figure at the bottom. */
@Composable
internal fun HomeRail(
    tabs: List<HomeTab>,
    selected: HomeTab?,
    needsYou: Int,
    account: @Composable () -> Unit,
    onCreate: () -> Unit,
    onSearch: (() -> Unit)?,
    onSelect: (HomeTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type.label
    BoxWithConstraints(modifier.fillMaxHeight().padding(top = 4.dp, bottom = 8.dp)) {
        val scale = ((maxWidth - placeGap) / widestLabel(tabs, type)).coerceAtMost(1f)
        // A little less, or rounding could still cut the widest label.
        val style = if (scale < 1f) type.copy(fontSize = type.fontSize * scale * 0.99f, lineHeight = type.lineHeight * scale) else type
        val labelHeight = with(LocalDensity.current) { style.lineHeight.toDp() }
        val motion = if (railShowsFigure(maxHeight, tabs.size, labelHeight, onSearch != null)) {
            rememberFigureMotion(needsYou > 0, moves = true)
        } else null
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(railGap)) {
            account()
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(railGap)) {
                FilledIconButton(onClick = onCreate, modifier = Modifier.size(railButton), shape = RoundedCornerShape(12.dp),
                    colors = IconButtonDefaults.filledIconButtonColors(
                        containerColor = colors.surfaceInvert, contentColor = colors.contentInvert)) {
                    Icon(painterResource(R.drawable.ic_queue_edit), stringResource(R.string.new_chat))
                }
                if (onSearch != null) IconButton(onClick = onSearch, modifier = Modifier.size(railTarget)) {
                    Icon(painterResource(R.drawable.ic_search), stringResource(R.string.jump_title))
                }
                Column(Modifier.fillMaxWidth().selectableGroup(), verticalArrangement = Arrangement.spacedBy(railGap)) {
                    tabs.forEachIndexed { index, tab ->
                        RailPlace(tab, tab == selected, style, tab.needsYouLabel(needsYou)) {
                            motion?.taps?.trySend(FigureTap.Tab(lookAt(index, tabs.size)))
                            onSelect(tab)
                        }
                    }
                }
            }
            if (motion != null) Surface(
                Modifier.size(figureWidth, figureHeight),
                shape = RoundedCornerShape(16.dp),
                color = colors.surfaceSecondary,
                border = if (colors == CoderDarkPalette) null else BorderStroke(1.dp, colors.borderDefault),
            ) { CoderFigure(motion, Modifier.fillMaxSize()) }
        }
    }
}

@Composable
private fun RailPlace(tab: HomeTab, selected: Boolean, style: TextStyle, description: String?, onSelect: () -> Unit) {
    val colors = CoderTheme.colors
    val color = selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
    Column(Modifier.fillMaxWidth().selectable(selected, role = Role.Tab, onClick = onSelect),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(placeGap)) {
        Surface(Modifier.size(56.dp, placeIcon), RoundedCornerShape(8.dp), color = selectionColor(selected, colors.surfaceSelected)) {
            Icon(painterResource(tab.icon), null, Modifier.padding(vertical = 5.dp), tint = color)
        }
        Text(stringResource(tab.label), if (description == null) Modifier else Modifier.semantics { contentDescription = description },
            color = color, style = style, textAlign = TextAlign.Center, maxLines = 1, softWrap = false, overflow = TextOverflow.Visible)
    }
}
