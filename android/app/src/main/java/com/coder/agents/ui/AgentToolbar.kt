package com.coder.agents.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight

import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun DemoBadge() {
    val colors = CoderTheme.colors
    Text(stringResource(R.string.demo_label),
        Modifier.background(colors.surfaceSecondary, RoundedCornerShape(12.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
        style = CoderTheme.type.caption, color = colors.contentPrimary, maxLines = 1)
}

@Composable
internal fun AccountButton(host: String, initials: String, avatar: String? = null, onAccount: () -> Unit) {
    val accountLabel = stringResource(R.string.toolbar_account, host)
    IconButton(onClick = onAccount, modifier = Modifier.semantics { contentDescription = accountLabel }) {
        Avatar(host, avatar, 32.dp, initials = initials)
    }
}

@Composable
internal fun selectionColor(selected: Boolean, active: Color, inactive: Color = active.copy(alpha = 0f)): Color =
    animateColorAsState(if (selected) active else inactive, tween(150), label = "selectionColor").value

@Composable
internal fun AgentChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    leading: (@Composable () -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    enabled: Boolean = true,
) {
    val colors = CoderTheme.colors
    val fill = selectionColor(selected, colors.surfaceTertiary)
    val edge = selectionColor(selected, colors.borderSecondary, colors.borderDefault)
    val labelTint = if (leading == null) selectionColor(selected, colors.contentPrimary, colors.contentSecondary)
        else colors.contentPrimary
    FilterChip(
        selected = selected,
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        label = { Text(label, style = CoderTheme.type.bodySmall, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        trailingIcon = trailing,
        leadingIcon = if (selected) {
            { Icon(painterResource(R.drawable.ic_check), null, Modifier.size(16.dp)) }
        } else leading,
        shape = RoundedCornerShape(6.dp),
        border = FilterChipDefaults.filterChipBorder(
            enabled = enabled,
            selected = selected,
            borderColor = edge,
            selectedBorderColor = edge,
        ),
        colors = FilterChipDefaults.filterChipColors(
            containerColor = fill,
            labelColor = labelTint,
            iconColor = colors.contentSecondary,
            selectedContainerColor = fill,
            selectedLabelColor = labelTint,
            selectedLeadingIconColor = colors.contentPrimary,
        ),
    )
}

@Composable
internal fun SearchField(
    search: String,
    onSearch: (String) -> Unit,
    placeholder: String,
    modifier: Modifier,
    autofocus: Boolean = false,
    requester: FocusRequester = remember { FocusRequester() },
    onGo: (() -> Unit)? = null,
    trailing: @Composable () -> Unit = {},
) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.body
    LaunchedEffect(autofocus) { if (autofocus) requester.requestFocus() }
    var focused by remember { mutableStateOf(false) }
    // Text set from outside puts the cursor at its end.
    var typed by remember { mutableStateOf(TextFieldValue()) }
    val value = if (typed.text == search) typed else TextFieldValue(search, TextRange(search.length))
    Row(
        modifier.fillMaxWidth().fieldFocusRing(focused, 8.dp)
            .border(1.dp, if (focused) colors.contentLink else colors.borderDefault, RoundedCornerShape(8.dp)),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BasicTextField(
            value = value,
            onValueChange = {
                typed = it
                if (it.text != search) onSearch(it.text)
            },
            singleLine = true,
            textStyle = style.copy(color = colors.contentPrimary),
            cursorBrush = SolidColor(colors.contentLink),
            keyboardOptions = if (onGo == null) KeyboardOptions.Default else KeyboardOptions(imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = onGo?.let { go -> { go() } }),
            modifier = Modifier.weight(1f).focusRequester(requester).onFocusChanged { focused = it.isFocused }
                .semantics { contentDescription = placeholder },
            decorationBox = { inner ->
                Row(
                    Modifier.heightIn(min = 48.dp).padding(start = 14.dp, end = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Icon(painterResource(R.drawable.ic_search), null, Modifier.size(24.dp), colors.contentSecondary)
                    Box(Modifier.weight(1f).padding(vertical = 12.dp)) {
                        if (search.isEmpty()) Text(placeholder, style = style, color = colors.contentSecondary)
                        inner()
                    }
                }
            },
        )
        trailing()
    }
}

@Composable
internal fun Modifier.fieldFocusRing(focused: Boolean, radius: Dp): Modifier {
    if (!focused) return this
    val color = CoderTheme.colors.contentLink.copy(alpha = 0.35f)
    return drawBehind {
        val stroke = 2.dp.toPx()
        inset(-stroke / 2) {
            drawRoundRect(color, cornerRadius = CornerRadius(radius.toPx() + stroke / 2), style = Stroke(stroke))
        }
    }
}
