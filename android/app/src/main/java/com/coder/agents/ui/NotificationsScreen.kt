package com.coder.agents.ui

import androidx.annotation.StringRes
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

internal data class NotificationChoices(
    val needsYou: Boolean = true,
    val failures: Boolean = true,
    val working: Boolean = true,
    val finishes: Boolean = false,
    val lock: Boolean = false,
)

internal enum class NotificationKind(
    val key: String,
    @param:StringRes val title: Int,
    @param:StringRes val subtitle: Int,
    val enabled: (NotificationChoices) -> Boolean,
    val change: NotificationChoices.(Boolean) -> NotificationChoices,
) {
    NeedsYou("needs_you", R.string.notify_needs_you, R.string.notify_needs_you_sub, NotificationChoices::needsYou, { copy(needsYou = it) }),
    Failures("failures", R.string.notify_failures, R.string.notify_failures_sub, NotificationChoices::failures, { copy(failures = it) }),
    Working("working", R.string.notify_working, R.string.notify_working_sub, NotificationChoices::working, { copy(working = it) }),
    Finishes("finishes", R.string.notify_finishes, R.string.notify_finishes_sub, NotificationChoices::finishes, { copy(finishes = it) }),
}

@Composable
internal fun NotificationsScreen(
    choices: NotificationChoices,
    canLock: Boolean,
    onChange: (NotificationChoices) -> Unit,
    onBack: () -> Unit,
    onAllow: () -> Unit,
    onSkip: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    OnboardingPage(sidePadding = 16.dp) {
        Row(Modifier.height(64.dp).offset(x = (-12).dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
        }
        Text(
            stringResource(R.string.notify_title), style = type.title,
            modifier = Modifier.padding(horizontal = 8.dp).padding(top = 8.dp).semantics { heading() },
        )
        Text(
            stringResource(R.string.notify_body), style = type.body, color = colors.contentSecondary,
            modifier = Modifier.padding(horizontal = 8.dp).padding(top = 12.dp, bottom = 20.dp),
        )
        Text(stringResource(R.string.notify_group), style = type.label, color = colors.contentSecondary,
            modifier = Modifier.padding(start = 4.dp, bottom = 8.dp))
        SwitchGroup(NotificationKind.entries.map { kind ->
            SwitchRowSpec(kind.title, kind.subtitle, kind.enabled(choices), true) { onChange(kind.change(choices, it)) }
        })
        Spacer(Modifier.height(20.dp))
        Text(stringResource(R.string.lock_group), style = type.label, color = colors.contentSecondary,
            modifier = Modifier.padding(start = 4.dp, bottom = 8.dp))
        SwitchGroup(
            listOf(
                SwitchRowSpec(R.string.lock_title, R.string.lock_sub, choices.lock, canLock) {
                    onChange(choices.copy(lock = it))
                },
            ),
        )
        Spacer(Modifier.height(24.dp))
        Spacer(Modifier.weight(1f))
        Column(Modifier.padding(horizontal = 8.dp)) {
            CoderButton(stringResource(R.string.allow_notifications), onAllow)
            Spacer(Modifier.height(4.dp))
            TextButton(onClick = onSkip, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(stringResource(R.string.not_now), style = type.listTitle, color = colors.contentSecondary)
            }
        }
    }
}

internal data class SwitchRowSpec(
    @param:StringRes val title: Int,
    @param:StringRes val sub: Int,
    val checked: Boolean,
    val enabled: Boolean,
    val onCheckedChange: (Boolean) -> Unit,
)

@Composable
internal fun SwitchGroup(rows: List<SwitchRowSpec>) {
    val colors = CoderTheme.colors
    Column(Modifier.border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp))) {
        rows.forEachIndexed { index, row ->
            if (index > 0) HorizontalDivider(color = colors.borderDefault)
            SwitchRowItem(row)
        }
    }
}

@Composable
private fun SwitchRowItem(row: SwitchRowSpec) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Row(
        Modifier.fillMaxWidth().heightIn(min = 64.dp)
            .toggleable(
                value = row.checked,
                enabled = row.enabled,
                role = Role.Switch,
                onValueChange = row.onCheckedChange,
            ).padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(row.title), style = type.listTitle)
            Text(stringResource(row.sub), style = type.listSupporting, color = colors.contentSecondary)
        }
        Switch(
            checked = row.checked,
            modifier = Modifier.scale(0.85f),
            onCheckedChange = null,
            enabled = row.enabled,
            colors = SwitchDefaults.colors(
                checkedTrackColor = colors.surfaceInvert,
                checkedThumbColor = colors.surfacePrimary,
                uncheckedTrackColor = Color.Transparent,
                uncheckedBorderColor = colors.borderControl,
                uncheckedThumbColor = colors.borderControl,
            ),
        )
    }
}
