package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.coder.agents.R
import com.coder.agents.conversation.UsageFeed
import com.coder.agents.conversation.UsageSeverity
import com.coder.agents.conversation.quotaSection
import com.coder.agents.ui.theme.CoderTheme

internal val LocalPageAccount = compositionLocalOf<@Composable () -> Unit> { {} }

internal fun nearLimit(severities: List<UsageSeverity>): Boolean =
    severities.any { it != UsageSeverity.Normal }

@Composable
internal fun PageAccountButton(
    host: String,
    initials: String,
    avatar: String?,
    demo: Boolean,
    usage: UsageFeed,
    onAccount: () -> Unit,
) {
    val colors = CoderTheme.colors
    val accountLabel = stringResource(R.string.toolbar_account, host)
    val limitState = stringResource(R.string.page_account_limit)
    if (!demo) ObserveUsage(usage)
    val limited = nearLimit(listOfNotNull(usage.menuSpend?.spend?.severity,
        quotaSection(usage.quota, usage.workspaceCount)?.first?.severity))
    Box(
        Modifier.size(48.dp)
            .clickable(role = Role.Button, onClickLabel = accountLabel, onClick = onAccount)
            .semantics {
                contentDescription = accountLabel
                if (limited) stateDescription = limitState
            },
        contentAlignment = Alignment.Center,
    ) {
        Box(Modifier.size(44.dp).background(colors.surfaceRaised, CircleShape).border(1.dp, colors.borderDefault, CircleShape))
        if (demo) DemoPicture(36.dp, radius = 18.dp) else Avatar(host, avatar, 36.dp, initials = initials, radius = 18.dp)
        if (limited) {
            Box(
                Modifier.align(Alignment.TopEnd)
                    .size(16.dp).background(colors.contentWarning, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    "!",
                    color = Color.Black,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    lineHeight = 11.sp,
                    style = LocalTextStyle.current.copy(
                        platformStyle = PlatformTextStyle(includeFontPadding = false),
                        lineHeightStyle = LineHeightStyle(
                            LineHeightStyle.Alignment.Center,
                            LineHeightStyle.Trim.Both,
                        ),
                    ),
                )
            }
        }
    }
}
