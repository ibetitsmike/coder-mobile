package com.coder.agents.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.Account
import com.coder.agents.auth.Deployments
import com.coder.agents.ui.theme.CoderTheme

@Composable
internal fun DeploymentPicker(deployments: Deployments, select: (Account) -> Unit, add: (Account?) -> Unit,
    remove: (Account) -> Unit, dismiss: () -> Unit) {
    val title = stringResource(R.string.deployments)
    var removing by remember { mutableStateOf<Account?>(null) }
    if (deployments.accounts.isEmpty()) return LaunchedEffect(Unit) { dismiss() }
    removing?.let { account ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(stringResource(R.string.remove_deployment_title)) },
            text = { Text(stringResource(R.string.remove_deployment_message, account.host)) },
            confirmButton = {
                TextButton(onClick = {
                    removing = null
                    remove(account)
                }) { Text(stringResource(R.string.remove_deployment), color = CoderTheme.colors.contentDestructive) }
            },
            dismissButton = { TextButton(onClick = { removing = null }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
    AgentSheet(onDismissRequest = dismiss, modifier = Modifier.semantics { paneTitle = title }) {
        Text(title, Modifier.padding(horizontal = 24.dp, vertical = 12.dp), style = CoderTheme.type.heading)
        LazyColumn(Modifier.weight(1f, fill = false).selectableGroup()) {
            items(listOfNotNull(deployments.active) + deployments.others, key = { it.host }) { account ->
                val active = account === deployments.active
                Row(
                    Modifier.fillMaxWidth().selectable(active, role = Role.RadioButton,
                        onClick = { if (active) dismiss() else select(account) }).padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RadioButton(selected = active, onClick = null)
                    Spacer(Modifier.width(12.dp))
                    // The switcher also opens outside the signed-in screens.
                    CompositionLocalProvider(LocalProjectIcons provides remember(account) { DeploymentIcons(account.origin) }) {
                        Avatar(account.username, account.avatar?.url?.toString(), 32.dp)
                    }
                    Column(Modifier.weight(1f).padding(start = 12.dp)) {
                        Text(account.host, style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.MiddleEllipsis)
                        Text(account.username, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                    }
                    if (active) IconButton(onClick = { add(account) }) {
                        Icon(painterResource(R.drawable.ic_queue_edit), stringResource(R.string.queue_edit))
                    } else Box {
                        var menu by remember { mutableStateOf(false) }
                        IconButton(onClick = { menu = true }) {
                            Icon(painterResource(R.drawable.ic_more), stringResource(R.string.action_more))
                        }
                        AgentMenu(menu, onDismissRequest = { menu = false }) {
                            DropdownMenuItem(text = { Text(stringResource(R.string.queue_edit)) }, onClick = {
                                menu = false
                                add(account)
                            })
                            DropdownMenuItem(text = { Text(stringResource(R.string.remove_deployment), color = CoderTheme.colors.contentDestructive) },
                                onClick = {
                                    menu = false
                                    removing = account
                                })
                        }
                    }
                }
            }
        }
        HorizontalDivider(color = CoderTheme.colors.borderDefault)
        TextButton(onClick = { add(null) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(stringResource(R.string.add_deployment))
        }
    }
}
