package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.TurnError
import com.coder.agents.conversation.TurnRetry
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.HttpUrl.Companion.toHttpUrl

// getErrorTitle (chatStatusHelpers.ts:26-58).
private fun failureTitle(kind: String?, other: Int) = when (kind) {
    "overloaded" -> R.string.failure_overloaded
    "rate_limit" -> R.string.failure_rate_limit
    "timeout" -> R.string.failure_timeout
    "stream_silence_timeout" -> R.string.failure_stalled
    "auth" -> R.string.failure_auth
    "config" -> R.string.failure_config
    "usage_limit" -> R.string.failure_usage_limit
    "missing_key" -> R.string.failure_missing_key
    "provider_disabled" -> R.string.failure_provider_disabled
    "content_filter" -> R.string.failure_content_filter
    "hook_dispatch_failed" -> R.string.failure_hook
    "hook_denied" -> R.string.failure_policy
    else -> other
}

/** What went wrong in the last turn (ChatStatusCallout.tsx). */
@Composable
internal fun FailureCard(error: TurnError) {
    val colors = CoderTheme.colors
    TurnCard(failureTitle(error.kind, R.string.failure_other), error.message ?: stringResource(R.string.conversation_processing_failed),
        R.drawable.ic_error, colors.contentDestructive, error.statusPage) {
        if (error.detail != null) Text(error.detail, Modifier.fillMaxWidth()
            .background(colors.surfaceSecondary, RoundedCornerShape(8.dp))
            .heightIn(max = 200.dp).verticalScroll(rememberScrollState()).padding(8.dp),
            style = CoderTheme.type.code, color = colors.contentPrimary)
        if (error.httpStatus != null) Text(stringResource(R.string.failure_http, error.httpStatus), style = CoderTheme.type.caption,
            color = colors.contentSecondary)
    }
}

@Composable
internal fun RetryCard(retry: TurnRetry, progress: @Composable (TurnRetry) -> Unit) {
    val colors = CoderTheme.colors
    val plain = retry.kind == null || retry.kind == "generic"
    TurnCard(failureTitle(retry.kind, R.string.failure_retrying), retry.error.ifBlank { stringResource(R.string.conversation_retrying) },
        R.drawable.ic_git_refresh, if (plain) colors.contentLink else colors.contentWarning, retry.statusPage) { progress(retry) }
}

@Composable
private fun TurnCard(title: Int, message: String, icon: Int, tint: Color, statusPage: String?, more: @Composable () -> Unit) {
    val context = LocalContext.current
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val shape = RoundedCornerShape(12.dp)
    Row(Modifier.padding(bottom = 12.dp).fillMaxWidth().background(tint.copy(alpha = 0.10f), shape)
        .border(1.dp, tint.copy(alpha = 0.35f), shape).padding(12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(painterResource(icon), null, Modifier.padding(top = 2.dp).size(16.dp), tint = tint)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            SelectionContainer {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(stringResource(title), style = type.listTitle, color = colors.contentPrimary)
                    Text(message, style = type.bodySmall, color = colors.contentSecondary)
                    more()
                }
            }
            if (statusPage != null) Text(stringResource(R.string.failure_status),
                Modifier.clickable(role = Role.Button) { context.openWebLink(statusPage.toHttpUrl()) }
                    .sizeIn(minWidth = 48.dp, minHeight = 48.dp).wrapContentHeight(),
                style = type.bodySmall, color = colors.contentLink)
        }
    }
}
