package com.coder.agents.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
    dismiss: () -> Unit, approveAvatar: (() -> Unit)?) {
    val title = stringResource(R.string.deployments)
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
                    Column(Modifier.weight(1f).padding(start = 16.dp)) {
                        Text(account.host, style = CoderTheme.type.listTitle, maxLines = 2, overflow = TextOverflow.MiddleEllipsis)
                        Text(account.username, style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                    }
                    IconButton(onClick = { add(account) }) {
                        Icon(painterResource(R.drawable.ic_queue_edit), stringResource(R.string.queue_edit))
                    }
                }
            }
        }
        HorizontalDivider(color = CoderTheme.colors.borderDefault)
        val avatar = deployments.active?.avatar
        if (avatar?.external == true && approveAvatar != null) {
            TextButton(onClick = approveAvatar) {
                val origin = avatar.url.resolve("/")!!.toString().removeSuffix("/")
                Text(stringResource(R.string.markdown_image_load_from, origin))
            }
        }
        TextButton(onClick = { add(null) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
            Text(stringResource(R.string.add_deployment))
        }
    }
}
