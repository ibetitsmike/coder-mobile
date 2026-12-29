package com.coder.agents.ui

import android.text.format.DateUtils
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.BuildConfig
import com.coder.agents.R
import com.coder.agents.auth.Discovery
import com.coder.agents.auth.Discovery.Failure
import com.coder.agents.auth.deploymentOrigin
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import okhttp3.HttpUrl

@Composable
internal fun DeploymentScreen(
    onBack: () -> Unit,
    check: suspend (String) -> Discovery,
    onContinue: (Discovery.Found) -> Unit,
    busy: Boolean = false,
    initialAddress: String = "",
    signInError: Int? = null,
    onResetRecovery: () -> Unit = {},
    recents: List<Pair<String, Long>> = emptyList(),
    onRemoveRecent: (String) -> Unit = {},
    onTokenPage: (HttpUrl) -> Unit = {},
    onToken: (HttpUrl, String, onFailure: (Int) -> Unit) -> Unit = { _, _, _ -> },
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
    var help by remember { mutableStateOf(false) }
    if (help) AddressHelp { help = false }
    // A browser sign-in fails only after its deployment was found.
    val tokenOrigin = if (signInError != null) deploymentOrigin(address) else status.tokenOrigin
    var pasting by rememberSaveable(address) { mutableStateOf(false) }
    if (pasting && tokenOrigin != null) TokenSheet(tokenOrigin, busy, onTokenPage, onToken) { pasting = false }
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
        val retryable = result is Discovery.Failed && result.reason != Failure.Address
        when {
            result is Discovery.Found -> DeploymentResult(result)
            retryable -> WhatToCheck(result as Discovery.Failed)
            signInError == null && recents.isNotEmpty() ->
                RecentDeployments(recents, busy, onSelect = field::setTextAndPlaceCursorAtEnd, onRemove = onRemoveRecent)
        }
        Spacer(Modifier.height(24.dp))
        Spacer(Modifier.weight(1f))
        OnboardingNote(R.drawable.ic_external, stringResource(R.string.browser_note))
        if (signInError != null || retryable) {
            CoderButton(stringResource(R.string.try_again), onClick = { onResetRecovery(); retry++ })
            if (tokenOrigin != null) TokenButton(enabled = !busy) { pasting = true }
        } else {
            CoderButton(
                stringResource(R.string.continue_in_browser),
                onClick = { if (result is Discovery.Found) onContinue(result) },
                enabled = result is Discovery.Found && !busy,
            )
            if (tokenOrigin != null) TokenButton(enabled = !busy) { pasting = true }
            else TextButton(onClick = { help = true }, Modifier.align(Alignment.CenterHorizontally).padding(top = 4.dp)) {
                Text(stringResource(R.string.deployment_help), color = colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun ColumnScope.TokenButton(enabled: Boolean, onClick: () -> Unit) {
    TextButton(onClick, Modifier.align(Alignment.CenterHorizontally).padding(top = 4.dp), enabled = enabled) {
        Text(stringResource(R.string.token_use), color = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun AddressHelp(dismiss: () -> Unit) {
    val title = stringResource(R.string.deployment_help_title)
    AgentSheet(onDismissRequest = dismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(top = 12.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            val style = CoderTheme.type.body
            Text(title, Modifier.semantics { heading() }, style = CoderTheme.type.heading)
            Text(stringResource(R.string.deployment_help_browser), style = style, color = CoderTheme.colors.contentSecondary)
            Text(stringResource(R.string.deployment_help_admin), style = style, color = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
private fun RecentDeployments(recents: List<Pair<String, Long>>, busy: Boolean, onSelect: (String) -> Unit, onRemove: (String) -> Unit) {
    SectionTitle(stringResource(R.string.deployment_recent))
    Rows {
        recents.forEachIndexed { index, (host, signedOut) ->
            if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
            val day = DateUtils.getRelativeTimeSpanString(signedOut, System.currentTimeMillis(), DateUtils.DAY_IN_MILLIS).toString()
            Row(Modifier.clickable(enabled = !busy) { onSelect(host) }, verticalAlignment = Alignment.CenterVertically) {
                InfoRow(R.drawable.ic_clock, host, stringResource(R.string.deployment_signed_out, day), Modifier.weight(1f))
                IconButton(onClick = { onRemove(host) }) {
                    Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.deployment_recent_remove, host),
                        Modifier.size(18.dp), tint = CoderTheme.colors.contentSecondary)
                }
            }
        }
    }
}

private enum class Advice(@param:DrawableRes val icon: Int, @param:StringRes val title: Int, @param:StringRes val detail: Int) {
    Vpn(R.drawable.ic_receipt_shield, R.string.check_vpn, R.string.check_vpn_detail),
    Address(R.drawable.ic_queue_edit, R.string.check_address, R.string.check_address_detail),
    Administrator(R.drawable.ic_person, R.string.check_admin, R.string.check_admin_provider),
}

@Composable
private fun WhatToCheck(failure: Discovery.Failed) {
    val first = when (failure.reason) {
        Failure.Network -> Advice.Vpn
        Failure.NotCoder, Failure.OtherAddress, Failure.Address -> Advice.Address
        else -> Advice.Administrator
    }
    val administrator = when (failure.reason) {
        Failure.Provider -> R.string.check_admin_provider_setting
        Failure.Registration -> R.string.check_admin_registration
        Failure.Version -> R.string.check_admin_upgrade
        else -> Advice.Administrator.detail
    }
    SectionTitle(stringResource(R.string.check_title))
    Rows {
        (listOf(first) + (Advice.entries - first)).forEachIndexed { index, advice ->
            if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
            InfoRow(advice.icon, stringResource(advice.title),
                stringResource(if (advice == Advice.Administrator) administrator else advice.detail))
        }
    }
    val attempt = failure.attempt ?: return
    Row(Modifier.padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("${attempt.request} · ${attempt.result}", Modifier.weight(1f), style = CoderTheme.type.caption,
            color = CoderTheme.colors.contentSecondary)
        CopyButton(failure.details(), stringResource(R.string.check_copy))
    }
}

/** For a bug report, so not translated. */
internal fun Discovery.Failed.details() = """
    Deployment: https://$host
    App: Coder Agents for Android ${BuildConfig.VERSION_NAME}
    Server: ${version.ifEmpty { "unknown" }}
    Last request: ${attempt?.request}
    Result: ${attempt?.result}
    Error: $reason
""".trimIndent()

@Composable
private fun SectionTitle(text: String) {
    Text(text, Modifier.padding(top = 24.dp, bottom = 8.dp).semantics { heading() }, style = CoderTheme.type.bodySmall,
        fontWeight = FontWeight.Medium)
}

@Composable
private fun Rows(content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    Column(Modifier.fillMaxWidth().clip(shape).border(1.dp, CoderTheme.colors.borderDefault, shape), content = content)
}

@Composable
private fun InfoRow(@DrawableRes icon: Int, title: String, detail: String, modifier: Modifier = Modifier) {
    Row(modifier.padding(horizontal = 16.dp, vertical = 12.dp).semantics(mergeDescendants = true) {},
        Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        Icon(painterResource(icon), null, Modifier.size(20.dp), tint = CoderTheme.colors.contentSecondary)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = CoderTheme.type.listTitle)
            Text(detail, style = CoderTheme.type.listSupporting, color = CoderTheme.colors.contentSecondary)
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
    Failure.OtherAddress -> stringResource(R.string.other_address, host, other)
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
