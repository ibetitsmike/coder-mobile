package com.coder.agents.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.conversation.*
import com.coder.agents.ui.theme.CoderTheme
import kotlin.math.roundToInt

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

// One ring with its part of the menu. A null percent means there is no limit.
private class UsageSection(
    val title: String,
    val icon: Int,
    val percent: Double?,
    val severity: UsageSeverity,
    val detail: String,
    val lines: List<String> = emptyList(),
    val notice: String? = null,
    val help: String? = null,
)

// UsageIndicator.tsx shows no spend without a limit. A picked organization
// keeps it, so its picker stays in reach (DECISIONS P20).
@Composable
private fun spendSection(feed: UsageFeed): UsageSection? {
    val menu = feed.menuSpend ?: return null
    val spend = menu.spend
    val limit = spend?.spendLimit
    if (limit == null && menu.organizationSelection == null) return null
    val detail = when {
        spend == null -> stringResource(R.string.usage_ai_spend_unavailable)
        limit == null -> stringResource(R.string.usage_ai_spend_unlimited, formatCostMicros(spend.currentSpend))
        else -> stringResource(R.string.usage_ai_spend_detail, formatCostMicros(spend.currentSpend), formatCostMicros(limit)) +
            if (spend.isExceeded) " " + stringResource(R.string.usage_ai_spend_exceeded) else ""
    }
    return UsageSection(stringResource(R.string.usage_ai_spend_title), R.drawable.ic_coins,
        limit?.let { usageProgressPercentage(spend.currentSpend.toDouble(), it.toDouble()) },
        spend?.severity ?: UsageSeverity.Normal, detail,
        listOfNotNull(formatSpendPeriodLabel(menu.periodStart, menu.periodEnd).takeIf { spend != null }, refreshError(feed)),
        notice = pauseNotice(menu))
}

@Composable
private fun quotaSection(feed: UsageFeed): UsageSection? {
    val (quota, count) = quotaSection(feed.quota, feed.workspaceCount) ?: return null
    return UsageSection(stringResource(R.string.usage_quota_title), R.drawable.ic_tool_server, quota.percent, quota.severity,
        quotaDetail(quota, count), help = stringResource(R.string.usage_quota_help))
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

// Usage rings sit in the rail or beside the compact account button.
@Composable
internal fun UsageRings(feed: UsageFeed, sideBySide: Boolean = false, observe: Boolean = true) {
    if (observe) ObserveUsage(feed)
    val sections = listOfNotNull(spendSection(feed), quotaSection(feed))
    var expanded by remember { mutableStateOf(false) }
    LaunchedEffect(sections.isEmpty()) { if (sections.isEmpty()) expanded = false }
    AnimatedVisibility(
        visible = sections.isNotEmpty(),
        enter = fadeIn(animationSpec = tween<Float>(150)),
        exit = fadeOut(animationSpec = tween<Float>(150)),
    ) {
        val title = sections.singleOrNull()?.title ?: stringResource(R.string.usage_title)
        val description = sections.joinToString(", ") { section ->
            section.percent?.let { "${section.title} ${it.roundToInt()}%" } ?: section.title
        }
        val button = Modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button, onClickLabel = title) { expanded = true }
            .semantics { contentDescription = description }.sizeIn(minWidth = 48.dp, minHeight = 48.dp).padding(8.dp)
        Box {
            if (sideBySide) {
                Row(button, horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    for (section in sections) UsageRing(section)
                }
            } else {
                Column(button, horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
                    for (section in sections) UsageRing(section)
                }
            }
            AgentMenu(expanded, { expanded = false }, Modifier.width(280.dp)) {
                feed.menuSpend?.organizationSelection?.let { selection ->
                    OrganizationPicker(selection) { feed.selectedOrganizationId = it }
                    HorizontalDivider(color = CoderTheme.colors.borderDefault)
                }
                sections.forEachIndexed { index, section ->
                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                    MenuSection(section)
                }
            }
        }
    }
}

@Composable
private fun UsageRing(section: UsageSection) {
    val track = CoderTheme.colors.borderDefault
    val fill = section.severity.color()
    Box(Modifier.size(28.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val stroke = Stroke(2.dp.toPx(), cap = StrokeCap.Round)
            val start = Offset(stroke.width / 2, stroke.width / 2)
            val arc = Size(size.width - stroke.width, size.height - stroke.width)
            drawArc(track, 0f, 360f, false, start, arc, style = stroke)
            val percent = section.percent ?: 0.0
            if (percent > 0) drawArc(fill, -90f, (percent * 3.6).toFloat(), false, start, arc, style = stroke)
        }
        Icon(painterResource(section.icon), null, Modifier.size(14.dp), tint = fill)
    }
}

@Composable
private fun MenuSection(section: UsageSection) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var help by remember { mutableStateOf(false) }
    Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(section.title, Modifier.weight(1f), color = colors.contentPrimary, style = type.listTitle)
            section.percent?.let { Text("${it.roundToInt()}%", color = section.severity.color(), style = type.caption) }
        }
        section.percent?.let { UsageBar(it, section.severity) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(section.detail, Modifier.weight(1f), color = colors.contentSecondary, style = type.caption)
            if (section.help != null) IconButton(onClick = { help = !help }) {
                Icon(painterResource(R.drawable.ic_info), stringResource(R.string.usage_help_label, section.title),
                    Modifier.size(16.dp), tint = colors.contentSecondary)
            }
        }
        if (help) section.help?.let { Text(it, color = colors.contentSecondary, style = type.caption) }
        section.notice?.let { Text(it, color = colors.contentPrimary, style = type.caption) }
        for (line in section.lines) Text(line, color = colors.contentSecondary, style = type.caption)
    }
}

// UserDropdownOrgSelect.tsx, as an inline list so the menu stays open. Rows
// show initials, not the organization icon (DECISIONS P20).
@Composable
private fun OrganizationPicker(selection: UsageMenuSpend.OrganizationSelection, onSelect: (String) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var open by remember { mutableStateOf(false) }
    val label = stringResource(R.string.usage_organization_label, selection.shown.title)
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { open = !open }.semantics { contentDescription = label }
        .heightIn(min = 48.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        InitialsBadge(selection.shown.title)
        Text(selection.shown.title, Modifier.weight(1f), style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(14.dp).disclosure(open),
            tint = colors.contentSecondary)
    }
    if (open) for (entry in selection.organizations) {
        val severity = entry.severity
        val name = organizationLabel(entry)
        Row(Modifier.fillMaxWidth().clickable(role = Role.Button) { onSelect(entry.id); open = false }
            .semantics { contentDescription = name }.heightIn(min = 48.dp).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            InitialsBadge(entry.title)
            Text(entry.title, Modifier.weight(1f), style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (severity != UsageSeverity.Normal) Icon(painterResource(
                if (severity == UsageSeverity.Exceeded) R.drawable.ic_octagon_alert else R.drawable.ic_error),
                null, Modifier.size(14.dp), tint = severity.color())
            if (entry.id == selection.shown.id) Icon(painterResource(R.drawable.ic_check), null, Modifier.size(14.dp))
        }
    }
}

private val SpendOrganization.severity get() = viewedSpend(currentSpendMicros, effectiveBudget)?.severity ?: UsageSeverity.Normal

@Composable
internal fun organizationLabel(entry: SpendOrganization): String = when (entry.severity) {
    UsageSeverity.Normal -> entry.title
    UsageSeverity.Warning -> stringResource(R.string.usage_organization_warning, entry.title)
    UsageSeverity.Exceeded -> stringResource(R.string.usage_organization_exceeded, entry.title)
}

@Composable
private fun InitialsBadge(name: String) {
    val initials = name.split(' ').take(2).joinToString("") { it.take(1) }.uppercase()
    Box(Modifier.size(20.dp).clip(RoundedCornerShape(4.dp)).background(CoderTheme.colors.surfaceQuaternary),
        contentAlignment = Alignment.Center) {
        Text(initials, color = CoderTheme.colors.contentSecondary, style = CoderTheme.type.caption, maxLines = 1)
    }
}
