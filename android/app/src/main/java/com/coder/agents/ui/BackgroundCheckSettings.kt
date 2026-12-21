package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.alerts.checkIntervals
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun BackgroundCheckSettings(minutes: Int, onChange: (Int) -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.background_check_title), style = CoderTheme.type.label,
            color = CoderTheme.colors.contentSecondary)
        Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = CoderTheme.colors.surfaceSecondary) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                ChoiceField(stringResource(R.string.background_check_interval), listOf(0) + checkIntervals, minutes,
                    text = { option ->
                        if (option == 0) stringResource(R.string.background_check_off)
                        else pluralStringResource(R.plurals.background_check_every, option, option)
                    },
                    onSelect = onChange)
                Text(stringResource(R.string.background_check_sub), style = CoderTheme.type.body,
                    color = CoderTheme.colors.contentSecondary)
            }
        }
    }
}
