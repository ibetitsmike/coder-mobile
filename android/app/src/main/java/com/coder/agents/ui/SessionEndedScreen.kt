package com.coder.agents.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun SessionEndedScreen(host: String, onSignIn: () -> Unit, onSwitch: () -> Unit) = OnboardingPage {
    Spacer(Modifier.weight(1f))
    Icon(painterResource(R.drawable.ic_octagon_alert), null, Modifier.size(40.dp), tint = CoderTheme.colors.contentWarning)
    Text(stringResource(R.string.session_ended), Modifier.padding(top = 16.dp).semantics { heading() }, style = CoderTheme.type.title)
    Text(stringResource(R.string.session_ended_body, host), Modifier.padding(top = 12.dp, bottom = 32.dp),
        style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
    CoderButton(stringResource(R.string.session_sign_in), onSignIn)
    Spacer(Modifier.height(8.dp))
    CoderButton(stringResource(R.string.session_switch), onSwitch, outlined = true)
}
