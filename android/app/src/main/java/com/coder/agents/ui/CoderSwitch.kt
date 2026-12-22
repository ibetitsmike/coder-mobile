package com.coder.agents.ui

import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import com.coder.agents.ui.theme.CoderTheme

// Material's defaults draw an off switch's thumb in the border color, where it
// disappears into the track.
@Composable
internal fun coderSwitchColors(): SwitchColors {
    val colors = CoderTheme.colors
    return SwitchDefaults.colors(
        checkedTrackColor = colors.surfaceInvert,
        checkedThumbColor = colors.surfacePrimary,
        uncheckedTrackColor = Color.Transparent,
        uncheckedBorderColor = colors.borderControl,
        uncheckedThumbColor = colors.borderControl,
    )
}
