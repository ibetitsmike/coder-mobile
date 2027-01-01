package com.coder.agents.ui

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
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.scale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

private val railGap = 14.dp
private val railButton = 52.dp
private val railTarget = 48.dp
private val placeIcon = 32.dp
private val placeGap = 4.dp
private val railTop = 4.dp
private val railBottom = 8.dp

/** The height of everything in the rail. In a lower window the places scroll. */
internal fun railContent(places: Int, labelHeight: Dp, search: Boolean): Dp {
    val buttons = railTarget + railGap + railButton + if (search) railGap + railTarget else 0.dp
    return railTop + buttons + (railGap + placeIcon + placeGap + labelHeight) * places + railBottom
}

@Composable
internal fun railLabelStyle(tabs: List<HomeTab>, width: Dp): TextStyle {
    val type = CoderTheme.type.label
    val scale = ((width - placeGap) / widestLabel(tabs, type)).coerceAtMost(1f)
    // A little less, or rounding could still cut the widest label.
    return if (scale < 1f) type.copy(fontSize = type.fontSize * scale * 0.99f, lineHeight = type.lineHeight * scale) else type
}

/** The bar of a wide window: the picture, New chat, search and the places. */
@Composable
internal fun HomeRail(
    tabs: List<HomeTab>,
    selected: HomeTab?,
    needsYou: Int,
    style: TextStyle,
    motion: FigureMotionState?,
    account: @Composable () -> Unit,
    onCreate: () -> Unit,
    onSearch: (() -> Unit)?,
    onSelect: (HomeTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = CoderTheme.colors
    Column(modifier.fillMaxHeight().padding(top = railTop, bottom = railBottom), horizontalAlignment = Alignment.CenterHorizontally,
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
    }
}

/** The figure at the bottom of the window, which cuts it. In front of everything, but only its body takes taps. */
@Composable
internal fun RailFigure(place: FigurePlace, motion: FigureMotionState) {
    val density = LocalDensity.current
    val mirrored = LocalLayoutDirection.current == LayoutDirection.Rtl
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.tappableElement).clipToBounds()) {
        Box(Modifier.align(Alignment.BottomStart).offset(place.start, place.sink)) {
            CompositionLocalProvider(LocalDensity provides Density(density.density * peekScale, density.fontScale)) {
                CoderFigure(motion, Modifier.size(figureFrame).scale(if (mirrored) -1f else 1f, 1f), takesTaps = false)
            }
        }
        Box(Modifier.align(Alignment.BottomStart).offset(x = place.bodyStart)
            .size(place.bodyWidth, place.bodyHeight).figureTaps(motion))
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
