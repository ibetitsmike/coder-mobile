package com.coder.agents.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import com.coder.agents.R
import com.coder.agents.SignedIn
import com.coder.agents.SupportLink
import com.coder.agents.conversation.UsageSeverity
import com.coder.agents.conversation.formatBudgetUSD
import com.coder.agents.conversation.formatUsageNumber
import com.coder.agents.conversation.quotaSection
import com.coder.agents.conversation.usageProgressPercentage
import com.coder.agents.ui.theme.CoderTheme
import okhttp3.HttpUrl
import kotlin.coroutines.coroutineContext
import kotlin.math.abs
import kotlin.math.roundToInt

@Composable
internal fun AccountPanel(
    open: Boolean,
    // In a wide window it is a card beside the picture.
    beside: Boolean,
    signedIn: SignedIn,
    unread: Int,
    selection: ChatSelection,
    feedbackAddress: String,
    onSwitch: () -> Unit,
    onSignOutRequest: () -> Unit,
    onDismiss: () -> Unit,
) {
    val progress = remember { Animatable(0f) }
    var mounted by remember { mutableStateOf(false) }
    var pendingAction by remember { mutableStateOf<(() -> Unit)?>(null) }

    fun close(action: (() -> Unit)? = null) {
        if (!open) return
        pendingAction = action
        onDismiss()
    }

    LaunchedEffect(open) {
        if (open) {
            pendingAction = null
            mounted = true
        } else if (!mounted) return@LaunchedEffect
        val target = if (open) 1f else 0f
        if (coroutineContext[MotionDurationScale]?.scaleFactor == 0f) {
            progress.snapTo(target)
        } else {
            progress.animateTo(target, tween(if (open) 250 else 200))
        }
        if (!open) {
            val action = pendingAction
            pendingAction = null
            mounted = false
            action?.invoke()
        }
    }

    if (mounted) {
        ObserveUsage(signedIn.usage)
        val title = stringResource(R.string.account_panel_title)
        val closeLabel = stringResource(R.string.account_panel_close)
        Dialog(
            onDismissRequest = { close() },
            properties = DialogProperties(
                usePlatformDefaultWidth = false,
                dismissOnClickOutside = false,
                decorFitsSystemWindows = false,
            ),
        ) {
            val window = (LocalView.current.parent as? DialogWindowProvider)?.window
            LaunchedEffect(window) { window?.setDimAmount(0f) }
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val density = LocalDensity.current
                val panelWidth = with(density) {
                    minOf(maxWidth.toPx() * 0.85f, 320.dp.toPx())
                }
                val closeThreshold = with(density) { 48.dp.toPx() }
                Box(
                    Modifier.fillMaxSize().alpha(progress.value)
                        .background(Color.Black.copy(alpha = 0.5f))
                        .clickable(role = Role.Button, onClickLabel = closeLabel) { close() }
                        .semantics { contentDescription = closeLabel },
                )
                val shape = if (beside) RoundedCornerShape(16.dp) else RoundedCornerShape(topStart = 16.dp)
                val place = if (beside) {
                    val label = with(density) { CoderTheme.type.label.fontSize.toDp() }
                    Modifier.align(Alignment.TopStart)
                        .windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets(top = 28.dp, bottom = 16.dp)))
                        .padding(start = railLayout(maxWidth, label).width)
                        .width(320.dp).alpha(progress.value)
                        .clip(shape).border(1.dp, CoderTheme.colors.borderDefault, shape)
                } else {
                    Modifier.align(Alignment.CenterEnd)
                        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top))
                        .width(with(density) { panelWidth.toDp() }).fillMaxHeight()
                        .offset { IntOffset(((1f - progress.value) * panelWidth).roundToInt(), 0) }
                        .clip(shape)
                        .pointerInput(closeThreshold) {
                            var horizontalDrag = 0f
                            detectDragGestures(
                                onDragStart = { horizontalDrag = 0f },
                                onDrag = { change, dragAmount ->
                                    if (abs(dragAmount.x) > abs(dragAmount.y)) {
                                        if (dragAmount.x > 0) {
                                            horizontalDrag += dragAmount.x
                                            change.consume()
                                            if (horizontalDrag >= closeThreshold) close()
                                        } else {
                                            horizontalDrag = 0f
                                        }
                                    }
                                },
                            )
                        }
                }
                Box(
                    place.background(CoderTheme.colors.surfaceSecondary)
                        // A touch beside the rows must not reach the scrim, which closes the card.
                        .pointerInput(Unit) {}
                        .semantics { paneTitle = title },
                ) {
                    AccountPanelContent(
                        signedIn = signedIn,
                        unread = unread,
                        selection = selection,
                        feedbackAddress = feedbackAddress,
                        onSwitch = onSwitch,
                        onSignOutRequest = onSignOutRequest,
                        onAction = { action -> close(action) },
                        fills = !beside,
                    )
                }
            }
        }
    }
}

@Composable
private fun AccountPanelContent(
    signedIn: SignedIn,
    unread: Int,
    selection: ChatSelection,
    feedbackAddress: String,
    onSwitch: () -> Unit,
    onSignOutRequest: () -> Unit,
    onAction: (() -> Unit) -> Unit,
    fills: Boolean,
) {
    val session = signedIn.session
    val account = session.account
    val demo = session.demo
    val context = LocalContext.current
    val host = if (demo != null) stringResource(R.string.demo_deployment) else account.host
    val usage = listOfNotNull(
        signedIn.usage.menuSpend?.spend?.let { spend ->
            AccountUsage(
                label = stringResource(R.string.usage_ai_spend_title),
                value = if (spend.spendLimit != null) stringResource(
                    R.string.usage_summary_spend,
                    formatBudgetUSD(spend.currentSpend),
                    formatBudgetUSD(spend.spendLimit),
                ) else stringResource(
                    R.string.usage_summary_unlimited,
                    formatBudgetUSD(spend.currentSpend),
                ),
                percent = spend.spendLimit?.let {
                    usageProgressPercentage(spend.currentSpend.toDouble(), it.toDouble())
                } ?: 0.0,
                severity = spend.severity,
            )
        },
        quotaSection(signedIn.usage.quota, signedIn.usage.workspaceCount)?.first?.let { quota ->
            AccountUsage(
                label = stringResource(R.string.workspaces_title),
                value = if (quota.budget > 0) stringResource(
                    R.string.usage_summary_quota,
                    formatUsageNumber(quota.creditsConsumed),
                    formatUsageNumber(quota.budget),
                ) else stringResource(
                    R.string.usage_summary_quota_no_budget,
                    formatUsageNumber(quota.creditsConsumed),
                ),
                percent = quota.percent,
                severity = quota.severity,
            )
        },
    )
    val exit = if (demo != null) R.string.demo_exit else R.string.sign_out

    BoxWithConstraints((if (fills) Modifier.fillMaxSize() else Modifier)
        .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
        .navigationBarsPadding()) {
        val viewportHeight = if (fills) with(LocalDensity.current) { maxHeight.toPx().roundToInt() } else 0
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
            AccountPanelLayout(
                viewportHeight = viewportHeight,
                content = {
                    Column(Modifier.fillMaxWidth().padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (demo != null) DemoPicture(48.dp) else Avatar(
                                host,
                                account.avatar?.url?.toString(),
                                48.dp,
                                initials = account.username.take(2).uppercase(),
                            )
                            Column(Modifier.weight(1f).padding(start = 12.dp)) {
                                Text(
                                    if (demo != null) stringResource(R.string.demo_user) else account.username,
                                    style = CoderTheme.type.barTitle,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (demo != null) Text(
                                    stringResource(R.string.demo_signed_in),
                                    style = CoderTheme.type.bodySmall,
                                    color = CoderTheme.colors.contentSecondary,
                                )
                            }
                        }
                        Surface(
                            Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                            shape = RoundedCornerShape(8.dp),
                            color = Color.Transparent,
                            border = BorderStroke(1.dp, CoderTheme.colors.borderDefault),
                            tonalElevation = 0.dp,
                        ) {
                            Column(Modifier.fillMaxWidth()) {
                                Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp)) {
                                    Text(
                                        stringResource(R.string.account_panel_deployment),
                                        style = CoderTheme.type.label,
                                        color = CoderTheme.colors.contentSecondary,
                                    )
                                    Row(
                                        Modifier.fillMaxWidth().heightIn(min = 48.dp).then(
                                            if (demo == null) Modifier.clickable(role = Role.Button) { onAction(onSwitch) }
                                            else Modifier,
                                        ),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            host,
                                            Modifier.weight(1f),
                                            style = CoderTheme.type.mono,
                                            maxLines = 1,
                                            overflow = TextOverflow.MiddleEllipsis,
                                        )
                                        if (demo == null) Icon(
                                            painterResource(R.drawable.ic_conversation_chevron),
                                            null,
                                            Modifier.size(18.dp),
                                            tint = CoderTheme.colors.contentSecondary,
                                        )
                                    }
                                }
                                if (usage.isNotEmpty()) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                                usage.forEachIndexed { index, section ->
                                    if (index > 0) HorizontalDivider(color = CoderTheme.colors.borderDefault)
                                    AccountUsageRow(section)
                                }
                            }
                        }
                        AccountPanelRow(
                            R.drawable.ic_bell,
                            stringResource(R.string.settings_notifications),
                            trailing = {
                                if (unread > 0) {
                                    Text(
                                        unread.toString(),
                                        style = CoderTheme.type.caption,
                                        color = CoderTheme.colors.contentPrimary,
                                    )
                                    UnreadDot()
                                }
                            },
                            onClick = { onAction { selection.inbox = true } },
                        )
                        AccountPanelRow(R.drawable.ic_settings, stringResource(R.string.settings_title)) {
                            onAction { selection.openSettingsFromPanel() }
                        }
                        if (feedbackAddress.isNotEmpty()) {
                            AccountPanelRow(R.drawable.ic_external, stringResource(R.string.feedback_title)) {
                                onAction {
                                    selection.openSettingsFromPanel()
                                    selection.feedback = true
                                }
                            }
                        }
                        HelpRows(signedIn.supportLinks ?: SupportLink.fallback) { url -> onAction { context.openWebLink(url) } }
                    }
                },
                signOut = {
                    Column(Modifier.fillMaxWidth()) {
                        HorizontalDivider(color = CoderTheme.colors.borderDefault)
                        TextButton(
                            onClick = { onAction(onSignOutRequest) },
                            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                        ) {
                            Text(
                                stringResource(exit),
                                color = CoderTheme.colors.contentDestructive,
                                style = CoderTheme.type.button,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                },
            )
        }
    }
}

private class AccountUsage(
    val label: String,
    val value: String,
    val percent: Double,
    val severity: UsageSeverity,
)

@Composable
private fun AccountUsageRow(section: AccountUsage) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FlowRow(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalArrangement = Arrangement.spacedBy(4.dp),
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                section.label,
                style = CoderTheme.type.listTitle,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                section.value,
                style = CoderTheme.type.caption,
                color = if (section.severity == UsageSeverity.Normal) CoderTheme.colors.contentPrimary
                else section.severity.color(),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        UsageBar(section.percent, section.severity)
    }
}

/** One link opens from the row itself. More links show below it. */
@Composable
private fun HelpRows(links: List<SupportLink>, onOpen: (HttpUrl) -> Unit) {
    val single = links.singleOrNull()
    var expanded by rememberSaveable { mutableStateOf(false) }
    val state = if (single != null) null else stringResource(if (expanded) R.string.receipt_expanded else R.string.receipt_collapsed)
    AccountPanelRow(
        R.drawable.ic_help,
        stringResource(R.string.account_panel_help),
        Modifier.semantics { if (state != null) stateDescription = state },
        trailing = {
            Icon(
                painterResource(if (single != null) R.drawable.ic_external else R.drawable.ic_conversation_chevron),
                null,
                Modifier.size(18.dp).then(if (single != null) Modifier else Modifier.disclosure(expanded)),
                tint = CoderTheme.colors.contentSecondary,
            )
        },
    ) { if (single != null) onOpen(single.url) else expanded = !expanded }
    if (single == null && expanded) links.forEach { link ->
        AccountPanelRow(null, link.name.orEmpty(), trailing = {
            Icon(painterResource(R.drawable.ic_external), null, Modifier.size(18.dp), tint = CoderTheme.colors.contentSecondary)
        }) { onOpen(link.url) }
    }
}

@Composable
private fun AccountPanelRow(
    icon: Int?,
    label: String,
    modifier: Modifier = Modifier,
    trailing: @Composable (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    Row(
        modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (icon == null) Spacer(Modifier.width(20.dp)) else Icon(
            painterResource(icon),
            null,
            Modifier.size(20.dp),
            tint = CoderTheme.colors.contentSecondary,
        )
        Text(label, Modifier.weight(1f), style = CoderTheme.type.listTitle)
        trailing?.invoke()
    }
}

@Composable
private fun AccountPanelLayout(
    viewportHeight: Int,
    content: @Composable () -> Unit,
    signOut: @Composable () -> Unit,
) {
    Layout(
        content = {
            Column(Modifier.fillMaxWidth()) { content() }
            Column(Modifier.fillMaxWidth()) { signOut() }
        },
        modifier = Modifier.fillMaxWidth(),
    ) { measurables, constraints ->
        val main = measurables[0].measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
        val footer = measurables[1].measure(constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity))
        val desiredHeight = main.height + footer.height
        val height = maxOf(viewportHeight, desiredHeight)
        layout(constraints.maxWidth, height) {
            main.place(0, 0)
            footer.place(0, if (desiredHeight <= viewportHeight) height - footer.height else main.height)
        }
    }
}
