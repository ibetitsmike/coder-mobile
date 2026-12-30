package com.coder.agents.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun SessionEndedScreen(host: String, onSignIn: () -> Unit, onSwitch: () -> Unit) = RecoveryScreen(
    title = R.string.session_ended,
    body = R.string.session_ended_body,
    host = host,
    primary = R.string.session_sign_in,
    onPrimary = onSignIn,
    onSwitch = onSwitch,
)

@Composable
internal fun StartHeldScreen(
    host: String,
    canSwitch: Boolean,
    onTryAgain: () -> Unit,
    onSwitch: () -> Unit,
    onSignOut: () -> Unit,
) {
    var confirm by remember(host) { mutableStateOf(false) }
    RecoveryScreen(
        title = R.string.start_held,
        body = R.string.start_held_body,
        host = host,
        primary = R.string.try_again,
        onPrimary = onTryAgain,
        onSwitch = if (canSwitch) onSwitch else null,
        onSignOut = { confirm = true },
    )
    if (confirm) SignOutDialog(host, onSignOut = {
        confirm = false
        onSignOut()
    }, onDismiss = { confirm = false })
}

@Composable
private fun RecoveryScreen(
    title: Int,
    body: Int,
    host: String,
    primary: Int,
    onPrimary: () -> Unit,
    onSwitch: (() -> Unit)?,
    onSignOut: (() -> Unit)? = null,
) = OnboardingPage {
    Spacer(Modifier.weight(1f))
    Icon(painterResource(R.drawable.ic_octagon_alert), null, Modifier.size(40.dp), tint = CoderTheme.colors.contentWarning)
    Text(stringResource(title), Modifier.padding(top = 16.dp).semantics { heading() }, style = CoderTheme.type.title)
    Text(stringResource(body, host), Modifier.padding(top = 12.dp, bottom = 32.dp),
        style = CoderTheme.type.body, color = CoderTheme.colors.contentSecondary)
    CoderButton(stringResource(primary), onPrimary)
    if (onSwitch != null) {
        Spacer(Modifier.height(8.dp))
        CoderButton(stringResource(R.string.session_switch), onSwitch, outlined = true)
    }
    if (onSignOut != null) {
        Spacer(Modifier.height(8.dp))
        CoderButton(stringResource(R.string.sign_out), onSignOut, outlined = true)
    }
}
