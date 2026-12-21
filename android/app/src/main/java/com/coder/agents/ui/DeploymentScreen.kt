package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.Discovery
import com.coder.agents.auth.Discovery.Failure
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first

@Composable
internal fun DeploymentScreen(
    onBack: () -> Unit,
    check: suspend (String) -> Discovery,
    onContinue: (Discovery.Found) -> Unit,
    busy: Boolean = false,
    initialAddress: String = "",
    signInError: Int? = null,
    onResetRecovery: () -> Unit = {},
) {
    val field = rememberTextFieldState(initialAddress)
    val address = field.text.toString()
    var retry by remember { mutableIntStateOf(0) }
    var status by remember(address, retry, signInError) { mutableStateOf<Discovery>(Discovery.Editing) }
    LaunchedEffect(signInError) {
        if (signInError != null) {
            snapshotFlow { field.text.toString() }.first { it != address }
            onResetRecovery()
        }
    }
    LaunchedEffect(address, retry, signInError) {
        if (address.isBlank() || signInError != null) return@LaunchedEffect
        delay(500)
        status = Discovery.Checking
        status = check(address)
    }
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    OnboardingPage {
        Row(Modifier.height(64.dp).offset(x = (-20).dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack, enabled = !busy) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
        }
        Text(
            stringResource(R.string.deployment_title), style = type.title,
            modifier = Modifier.padding(top = 8.dp).semantics { heading() },
        )
        Text(
            stringResource(R.string.deployment_body), style = type.body, color = colors.contentSecondary,
            modifier = Modifier.padding(top = 12.dp, bottom = 30.dp),
        )
        AddressField(field, status, busy, signInError)
        val result = status
        if (result is Discovery.Found) DeploymentResult(result)
        Spacer(Modifier.height(24.dp))
        Spacer(Modifier.weight(1f))
        OnboardingNote(R.drawable.ic_external, stringResource(R.string.browser_note))
        val retryable = result is Discovery.Failed && result.reason != Failure.Address
        if (signInError != null || retryable) {
            CoderButton(stringResource(R.string.try_again), onClick = { onResetRecovery(); retry++ })
        } else {
            CoderButton(
                stringResource(R.string.continue_in_browser),
                onClick = { if (result is Discovery.Found) onContinue(result) },
                enabled = result is Discovery.Found && !busy,
            )
        }
    }
}

@Composable
private fun AddressField(field: TextFieldState, status: Discovery, busy: Boolean, signInError: Int?) {
    val error = signInError?.let { stringResource(it) } ?: (status as? Discovery.Failed)?.message()
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val label = stringResource(R.string.deployment_url)
    var focused by remember { mutableStateOf(false) }
    Text(label, style = type.bodySmall, fontWeight = FontWeight.Medium)
    Spacer(Modifier.height(8.dp))
    OutlinedTextField(
        state = field,
        readOnly = busy,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).onFocusChanged { focused = it.isFocused }
            .fieldFocusRing(focused && error == null, 6.dp)
            .semantics {
                contentDescription = label
                contentType = ContentType("url")
            },
        textStyle = type.body.copy(textDirection = TextDirection.Ltr),
        shape = RoundedCornerShape(6.dp),
        lineLimits = TextFieldLineLimits.SingleLine,
        contentPadding = PaddingValues(12.dp),
        isError = error != null,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = colors.contentLink,
            unfocusedBorderColor = colors.borderDefault,
            cursorColor = colors.contentLink,
        ),
        trailingIcon = {
            if (busy) CoderSpinner() else when (status) {
                Discovery.Checking -> CoderSpinner()
                is Discovery.Found -> Icon(painterResource(R.drawable.ic_check), null, tint = colors.contentSuccess)
                else -> Unit
            }
        },
    )
    Text(
        error ?: stringResource(R.string.deployment_url_hint),
        style = type.caption,
        color = if (error != null) colors.contentDestructive else colors.contentSecondary,
        modifier = Modifier.padding(top = 6.dp).semantics { liveRegion = LiveRegionMode.Polite },
    )
}

@Composable
private fun Discovery.Failed.message(): String = when (reason) {
    Failure.Address -> stringResource(R.string.invalid_address)
    Failure.Network -> stringResource(R.string.unreachable, host)
    Failure.NotCoder -> stringResource(R.string.not_coder, host)
    Failure.Version -> stringResource(R.string.unsupported, host, version)
    Failure.Provider -> stringResource(R.string.provider_disabled, host)
    Failure.Registration -> stringResource(R.string.registration_disabled, host)
    Failure.RateLimit -> stringResource(R.string.rate_limited, host)
}

@Composable
private fun DeploymentResult(found: Discovery.Found) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val shape = RoundedCornerShape(6.dp)
    val row = Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(horizontal = 17.dp, vertical = 10.dp)
    Column(
        Modifier.padding(top = 24.dp).border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp))
            .semantics { liveRegion = LiveRegionMode.Polite },
    ) {
        Row(row, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Box(
                Modifier.size(40.dp).background(colors.surfaceSecondary, shape).border(1.dp, colors.borderDefault, shape),
                contentAlignment = Alignment.Center,
            ) {
                Text(found.host.take(1).uppercase(), style = type.bodySmall, color = colors.contentSecondary)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.deployment_found), style = type.listTitle)
                Text(found.host, style = type.listSupporting, color = colors.contentSecondary,
                    maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            }
            Text(
                found.version.substringBefore('+'), style = type.caption, color = colors.badgeGreenContent,
                modifier = Modifier.widthIn(max = 110.dp).background(colors.badgeGreenSurface, shape)
                    .border(1.dp, colors.badgeGreenBorder, shape).padding(horizontal = 6.dp, vertical = 4.dp),
            )
        }
        HorizontalDivider(color = colors.borderDefault)
        Row(row, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_lock), null, Modifier.padding(horizontal = 8.dp), colors.contentSecondary)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.deployment_provider), style = type.listTitle)
                Text(stringResource(R.string.deployment_pkce), style = type.listSupporting, color = colors.contentSecondary)
            }
        }
    }
}
