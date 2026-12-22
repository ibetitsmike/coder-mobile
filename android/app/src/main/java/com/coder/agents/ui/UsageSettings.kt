package com.coder.agents.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.roundToInt

internal class UsageSummary(val text: String, val exceeded: Boolean = false)

// The Usage row's value (DECISIONS P1, O4).
@Composable
internal fun usageSummary(feed: UsageFeed): UsageSummary? {
    val spend = feed.menuSpend?.spend
    val quota = quotaSection(feed.quota, feed.workspaceCount)?.first
    return when {
        spend?.isExceeded == true -> UsageSummary(stringResource(R.string.usage_limit_exceeded), exceeded = true)
        spend?.spendLimit != null -> UsageSummary(stringResource(R.string.usage_summary_spend,
            formatBudgetUSD(spend.currentSpend), formatBudgetUSD(spend.spendLimit)))
        quota != null && quota.budget > 0 -> UsageSummary(stringResource(R.string.usage_summary_quota,
            formatUsageNumber(quota.creditsConsumed), formatUsageNumber(quota.budget)))
        quota != null -> UsageSummary(stringResource(R.string.usage_summary_quota_no_budget, formatUsageNumber(quota.creditsConsumed)))
        spend != null -> UsageSummary(stringResource(R.string.usage_summary_unlimited, formatBudgetUSD(spend.currentSpend)))
        else -> null
    }
}

// UserDropdownAISpend.tsx with its organization select, and the quota as the
// ring's menu shows it (DECISIONS P1).
@Composable
internal fun UsageSettings(feed: UsageFeed, onBack: () -> Unit, onExpired: () -> Unit) {
    ObserveUsage(feed, onExpired)
    SettingsPage(R.string.usage_title, onBack) {
        val menu = feed.menuSpend
        menu?.organizationSelection?.let { selection ->
            ChoiceField(stringResource(R.string.usage_organization), selection.organizations, selection.shown,
                text = { organizationLabel(it) }, onSelect = { feed.selectedOrganizationId = it.id })
        }
        if (menu != null) SpendCard(menu, refreshError(feed))
        quotaSection(feed.quota, feed.workspaceCount)?.let { (quota, count) ->
            UsageCard(stringResource(R.string.usage_quota_title), quota.percent, quota.severity) {
                Caption(quotaDetail(quota, count))
                Caption(stringResource(R.string.usage_quota_help))
            }
        }
    }
}

@Composable
private fun SpendCard(menu: UsageMenuSpend, error: String?) {
    val colors = CoderTheme.colors
    val spend = menu.spend
    val limit = spend?.spendLimit
    UsageCard(stringResource(R.string.usage_ai_spend_title), limit?.let { usageProgressPercentage(spend.currentSpend.toDouble(), it.toDouble()) },
        spend?.severity ?: UsageSeverity.Normal, amount = {
            if (spend != null) {
                val rest = if (limit == null) stringResource(R.string.usage_settings_limit_unlimited)
                    else stringResource(R.string.usage_settings_limit, formatBudgetUSD(limit))
                Text(buildAnnotatedString {
                    append(formatBudgetUSD(spend.currentSpend) + " ")
                    withStyle(SpanStyle(color = colors.contentSecondary)) { append(rest) }
                }, color = colors.contentPrimary, style = CoderTheme.type.body)
            }
        }) {
        if (spend == null) Caption(stringResource(R.string.usage_ai_spend_unavailable))
        else {
            pauseNotice(menu)?.let { Caption(it, colors.contentPrimary) }
            Caption(stringResource(R.string.usage_settings_period, formatSpendPeriodLabel(menu.periodStart, menu.periodEnd)))
        }
        error?.let { Caption(it) }
    }
}

@Composable
private fun UsageCard(title: String, percent: Double?, severity: UsageSeverity, amount: @Composable () -> Unit = {},
    details: @Composable () -> Unit) {
    val type = CoderTheme.type
    SettingsGroup {
        Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, Modifier.weight(1f), color = CoderTheme.colors.contentPrimary, style = type.listTitle)
                if (severity == UsageSeverity.Exceeded) {
                    Icon(painterResource(R.drawable.ic_octagon_alert), null, Modifier.size(14.dp), tint = severity.color())
                    Text(stringResource(R.string.usage_limit_exceeded), color = severity.color(), style = type.caption)
                } else if (percent != null) Text("${percent.roundToInt()}%", color = severity.color(), style = type.caption)
            }
            amount()
            if (percent != null) UsageBar(percent, severity)
            details()
        }
    }
}

@Composable
private fun Caption(text: String, color: Color = CoderTheme.colors.contentSecondary) =
    Text(text, color = color, style = CoderTheme.type.caption)
