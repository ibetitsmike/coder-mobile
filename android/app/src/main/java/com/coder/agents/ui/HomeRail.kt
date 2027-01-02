package com.coder.agents.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

private val railGap = 12.dp
// Between the close button and the first place. It scrolls away with the places.
private val railStart = 44.dp
private val railTarget = 48.dp
internal val placeGap = 4.dp
private val railTop = 4.dp
private val railBottom = 8.dp

/** The places at the side of a wide window, until the user closes it. */
@Composable
internal fun HomeRail(
    tabs: List<HomeTab>,
    selected: HomeTab?,
    needsYou: Int,
    style: TextStyle,
    onClose: () -> Unit,
    onSelect: (HomeTab) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier.fillMaxHeight().padding(top = railTop, bottom = railBottom), horizontalAlignment = Alignment.CenterHorizontally) {
        RoundButton(R.drawable.ic_cross, stringResource(R.string.rail_close), onClick = onClose)
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(top = railStart).selectableGroup(),
            verticalArrangement = Arrangement.spacedBy(railGap)) {
            tabs.forEach { tab -> RailPlace(tab, tab == selected, style, needsYou) { onSelect(tab) } }
        }
    }
}

/** A round button with a line around it, or filled when it creates something. */
@Composable
internal fun RoundButton(icon: Int, label: String, filled: Boolean = false, onClick: () -> Unit) {
    val colors = CoderTheme.colors
    IconButton(onClick = onClick, modifier = Modifier.size(railTarget), shape = CircleShape,
        colors = IconButtonDefaults.iconButtonColors(
            containerColor = if (filled) colors.surfaceInvert else Color.Transparent,
            contentColor = if (filled) colors.contentInvert else colors.contentPrimary)) {
        Box(Modifier.fillMaxSize().then(if (filled) Modifier else Modifier.border(1.dp, colors.borderDefault, CircleShape)),
            contentAlignment = Alignment.Center) { Icon(painterResource(icon), label, Modifier.size(20.dp)) }
    }
}

@Composable
private fun RailPlace(tab: HomeTab, selected: Boolean, style: TextStyle, needsYou: Int, onSelect: () -> Unit) {
    val colors = CoderTheme.colors
    Column(Modifier.fillMaxWidth().selectable(selected, role = Role.Tab, onClick = onSelect),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(placeGap)) {
        CompositionLocalProvider(LocalContentColor provides selectionColor(selected, colors.contentPrimary, colors.contentSecondary)) {
            TabIcon(tab, needsYou, Modifier.padding(vertical = 5.dp))
            TabLabel(tab, needsYou, style)
        }
    }
}
