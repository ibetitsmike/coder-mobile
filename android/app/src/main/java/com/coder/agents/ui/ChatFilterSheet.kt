package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.chats.ChatFilter
import com.coder.agents.chats.ChatFilters
import com.coder.agents.chats.ChatListGroupBy
import com.coder.agents.chats.ChatSourceOption
import com.coder.agents.chats.ChatStatusOption
import com.coder.agents.chats.PrStatus
import com.coder.agents.ui.theme.CoderTheme

// The web's "Filter agents" menu as a sheet (docs/10 screen 07, docs/06
// section 4.1). Changes apply at once, as the web menu does not close on
// select. Labels are the web's verbatim ones (FilterPopover.tsx).

@Composable
internal fun ChatFilterSheet(filters: ChatFilters, onFilters: (ChatFilters) -> Unit, dismiss: () -> Unit) {
    val count = filters.modifiedCount
    val title = filterTitle(count)
    AgentSheet(onDismissRequest = dismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp)) {
            Text(title, style = CoderTheme.type.heading, modifier = Modifier.padding(bottom = 12.dp))
            ChoiceField(stringResource(R.string.filter_grouped_by), ChatListGroupBy.entries, filters.groupBy,
                { option -> stringResource(if (option == ChatListGroupBy.Date) R.string.filter_group_date else R.string.filter_group_status) }) {
                onFilters(filters.copy(groupBy = it))
            }
            OptionSection(stringResource(R.string.filter_pr_status)) {
                for (status in PrStatus.entries) {
                    OptionRow(prStatusLabel(status), filters.prStatuses.contains(status)) {
                        onFilters(filters.selectPR(status, it))
                    }
                }
            }
            OptionSection(stringResource(R.string.filter_chat_status)) {
                for (status in ChatStatusOption.entries) {
                    OptionRow(statusLabel(status), filters.allStatuses.contains(status)) {
                        onFilters(filters.selectStatus(status, it))
                    }
                }
            }
            OptionSection(stringResource(R.string.filter_source)) {
                for (source in ChatSourceOption.entries) {
                    OptionRow(sourceLabel(source), filters.sources.contains(source)) {
                        onFilters(filters.selectSource(source, it))
                    }
                }
            }
            val colors = CoderTheme.colors
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .toggleable(filters.unread, role = Role.Switch, onValueChange = { onFilters(filters.selectUnread(it)) })
                .padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.filter_unread), Modifier.weight(1f), style = CoderTheme.type.listTitle)
                Switch(filters.unread, onCheckedChange = null, colors = SwitchDefaults.colors(
                    checkedTrackColor = colors.surfaceInvert,
                    checkedThumbColor = colors.surfacePrimary,
                    uncheckedTrackColor = Color.Transparent,
                    uncheckedBorderColor = colors.borderControl,
                    uncheckedThumbColor = colors.borderControl,
                ))
            }
            Text(stringResource(R.string.filter_archive_status), style = CoderTheme.type.label,
                color = colors.contentSecondary, modifier = Modifier.padding(top = 8.dp, bottom = 6.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                AgentChip(stringResource(R.string.filter_active), !filters.archived, onClick = {
                    onFilters(filters.selectArchived(active = true))
                })
                AgentChip(stringResource(R.string.filter_archived), filters.archived, onClick = {
                    onFilters(filters.selectArchived(active = false))
                })
            }
            TextButton(onClick = { onFilters(filters.reset()) }, enabled = count > 0,
                modifier = Modifier.fillMaxWidth().padding(top = 8.dp).heightIn(min = 48.dp)) {
                Text(stringResource(R.string.filter_reset), style = CoderTheme.type.listTitle)
            }
        }
    }
}

@Composable
private fun OptionSection(title: String, rows: @Composable () -> Unit) {
    Text(title, style = CoderTheme.type.label, color = CoderTheme.colors.contentSecondary,
        modifier = Modifier.padding(top = 12.dp, bottom = 4.dp))
    Column {
        rows()
    }
}

@Composable
private fun OptionRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
        .toggleable(checked, role = Role.Checkbox, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), style = CoderTheme.type.listTitle)
        Checkbox(checked = checked, onCheckedChange = null, colors = CheckboxDefaults.colors(
            checkedColor = CoderTheme.colors.contentLink,
            uncheckedColor = CoderTheme.colors.borderControl,
        ))
    }
}

@Composable
internal fun filterTitle(count: Int): String = when (count) {
    0 -> stringResource(R.string.filter_title)
    1 -> stringResource(R.string.filter_title_one)
    else -> pluralStringResource(R.plurals.filter_title_many, count, count)
}

@Composable
private fun prStatusLabel(status: PrStatus): String = stringResource(when (status) {
    PrStatus.Draft -> R.string.filter_pr_draft
    PrStatus.Open -> R.string.filter_pr_open
    PrStatus.Merged -> R.string.filter_pr_merged
    PrStatus.Closed -> R.string.filter_pr_closed
    PrStatus.None -> R.string.filter_pr_none
})

@Composable
internal fun statusLabel(status: ChatStatusOption): String = stringResource(when (status) {
    ChatStatusOption.RequiresAction -> R.string.chat_row_requires_action
    ChatStatusOption.Error -> R.string.error
    ChatStatusOption.Running -> R.string.working
    ChatStatusOption.Waiting -> R.string.chat_row_idle
    ChatStatusOption.Paused -> R.string.chat_row_paused
})

@Composable
private fun sourceLabel(source: ChatSourceOption): String = stringResource(when (source) {
    ChatSourceOption.CreatedByMe -> R.string.filter_source_created_by_me
    ChatSourceOption.SharedWithMe -> R.string.filter_source_shared_with_me
})

// The segmented control: All, Unread, Open PR, Working (docs/10 screen 07).
// Each segment is a preset of the same filter state the sheet edits.
@Composable
internal fun QuickFilters(selected: ChatFilter?, hasUnread: Boolean, onSelect: (ChatFilter) -> Unit) {
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (filter in ChatFilter.entries) {
            val label = stringResource(when (filter) {
                ChatFilter.All -> R.string.toolbar_filter_all
                ChatFilter.Unread -> R.string.chat_row_unread
                ChatFilter.OpenPr -> R.string.toolbar_filter_open_pr
                ChatFilter.Working -> R.string.working
            })
            AgentChip(label, selected == filter, onClick = { onSelect(filter) },
                trailing = if (filter == ChatFilter.Unread && hasUnread) {
                    { Box(Modifier.size(8.dp).background(CoderTheme.colors.contentLink, CircleShape)) }
                } else null)
        }
    }
}
