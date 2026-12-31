package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun ObserveUsage(feed: UsageFeed) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(feed, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { feed.observe() }
    }
}

@Composable
internal fun UsageSeverity.color(): Color = when (this) {
    UsageSeverity.Normal -> CoderTheme.colors.contentSecondary
    UsageSeverity.Warning -> CoderTheme.colors.contentWarning
    UsageSeverity.Exceeded -> CoderTheme.colors.contentDestructive
}

@Composable
internal fun UsageBar(percent: Double, severity: UsageSeverity) {
    val shape = RoundedCornerShape(3.dp)
    Box(Modifier.fillMaxWidth().height(6.dp).clip(shape).background(CoderTheme.colors.borderDefault)) {
        Box(Modifier.fillMaxHeight().fillMaxWidth((percent / 100).toFloat()).clip(shape).background(severity.color()))
    }
}

internal val WorkspaceQuota.percent get() = usageProgressPercentage(creditsConsumed.toDouble(), budget.toDouble())
internal val WorkspaceQuota.severity get() = usageSeverity(creditsConsumed.toDouble(), budget.toDouble())

@Composable
internal fun quotaDetail(quota: WorkspaceQuota, count: Int?): String {
    val used = formatUsageNumber(quota.creditsConsumed)
    val budget = formatUsageNumber(quota.budget)
    return when (count) {
        null -> stringResource(R.string.usage_quota_detail, used, budget)
        1 -> stringResource(R.string.usage_quota_detail_one, "1", used, budget)
        else -> stringResource(R.string.usage_quota_detail_other, formatUsageNumber(count.toLong()), used, budget)
    }
}

@Composable
internal fun pauseNotice(menu: UsageMenuSpend): String? = if (menu.spend?.isExceeded != true) null else stringResource(
    if (menu.organizationSelection == null) R.string.usage_ai_spend_paused else R.string.usage_ai_spend_paused_organization,
    formatSpendPeriodEnd(menu.periodEnd))

@Composable
internal fun refreshError(feed: UsageFeed): String? = feed.spendError?.let {
    stringResource(R.string.usage_ai_spend_refresh_failed, it.message ?: stringResource(R.string.usage_unknown_error))
}

private val SpendOrganization.severity get() = viewedSpend(currentSpendMicros, effectiveBudget)?.severity ?: UsageSeverity.Normal

@Composable
internal fun organizationLabel(entry: SpendOrganization): String = when (entry.severity) {
    UsageSeverity.Normal -> entry.title
    UsageSeverity.Warning -> stringResource(R.string.usage_organization_warning, entry.title)
    UsageSeverity.Exceeded -> stringResource(R.string.usage_organization_exceeded, entry.title)
}
