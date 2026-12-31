package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization

@Composable
internal fun AutomationFilterSheet(
    mine: Boolean,
    onMine: (Boolean) -> Unit,
    organizations: List<Organization>,
    organization: String?,
    onOrganization: (String?) -> Unit,
    dismiss: () -> Unit,
) {
    val count = (if (mine) 1 else 0) + (if (organization != null) 1 else 0)
    val title = filterTitle(count)
    AgentSheet(onDismissRequest = dismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(title, style = CoderTheme.type.heading, modifier = Modifier.padding(bottom = 12.dp))
            AutomationOrganizationChoice(organizations, organization, onOrganization)
            SettingsGroup {
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp)
                    .toggleable(mine, role = Role.Switch, onValueChange = onMine),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.automations_mine), Modifier.weight(1f), style = CoderTheme.type.listTitle)
                    Switch(mine, onCheckedChange = null, colors = coderSwitchColors())
                }
            }
            TextButton(onClick = {
                onMine(false)
                onOrganization(null)
            }, enabled = count > 0, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(stringResource(R.string.filter_reset), style = CoderTheme.type.listTitle)
            }
        }
    }
}
