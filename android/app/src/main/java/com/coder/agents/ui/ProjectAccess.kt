package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.PROJECT_ROLE_ADMIN
import com.coder.agents.chats.PROJECT_ROLE_USE
import com.coder.agents.chats.ProjectAccessEntry
import com.coder.agents.chats.ProjectAccessModel
import com.coder.agents.chats.projectRoles
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

// "Manage access" and "View access" (docs/06 section 7.9).
@Composable
internal fun ProjectAccessScreen(model: ProjectAccessModel, onBack: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    var picking by remember { mutableStateOf(false) }
    BackHandler(onBack = onBack)
    SettingsPage(if (model.canManage) R.string.project_access_manage else R.string.project_access_view, onBack) {
        val entries = model.entries
        if (model.canManage && entries != null) SettingsGroup {
            Column(Modifier.padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                ShareTargetButton(model.selection, enabled = model.pending == null) { picking = true }
                ChoiceField(stringResource(R.string.share_column_role), projectRoles, model.newRole, { roleLabel(it) },
                    enabled = model.pending == null) { model.newRole = it }
                Text(stringResource(if (model.newRole == PROJECT_ROLE_ADMIN) R.string.project_access_admin_description
                    else R.string.project_access_member_description), style = type.caption, color = colors.contentSecondary)
                Button(onClick = { scope.launch { model.add() } }, enabled = model.canAdd) {
                    if (model.pending != null && model.pending == model.selection?.id) CoderSpinner(label = null)
                    else Text(stringResource(R.string.project_access_add))
                }
            }
        }
        model.changeError?.let { error ->
            val http = error as? HttpFailure
            // A 403's own detail talks about viewing.
            ErrorLines(http?.apiMessage?.ifBlank { null } ?: stringResource(R.string.project_access_change_failed),
                if (http?.status == 403) stringResource(R.string.project_access_forbidden) else http?.detail)
        }
        when {
            entries != null -> SettingsGroup {
                entries.forEachIndexed { index, entry ->
                    key(entry.id) {
                        if (index > 0) HorizontalDivider(color = colors.borderDefault)
                        EntryRow(model, entry)
                    }
                }
            }
            model.failure != null -> SettingsLoadError { scope.launch { model.load() } }
            else -> Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
        }
        Text(stringResource(R.string.project_access_footer), style = type.bodySmall, color = colors.contentSecondary)
    }
    if (picking) ShareTargetPicker(model) { picking = false }
}

@Composable
private fun EntryRow(model: ProjectAccessModel, entry: ProjectAccessEntry) {
    val scope = rememberCoroutineScope()
    val subtitle = entry.group?.let { groupSubtitle(it) } ?: entry.username
    AccessRow(entry.name, subtitle, group = entry.group != null, avatar = entry.avatarUrl, saving = model.pending == entry.id) {
        val role = entry.role
        if (role == null) AccessBadge(stringResource(R.string.project_access_owner))
        else if (!model.isEditable(entry)) AccessBadge(roleLabel(role))
        else RoleMenu(role, projectRoles, { roleLabel(it) }, stringResource(R.string.project_access_menu, entry.name),
            enabled = model.pending == null, onRole = { scope.launch { model.setRole(entry, it) } },
            onRemove = { scope.launch { model.remove(entry) } })
    }
}

@Composable
private fun roleLabel(role: String): String = when (role) {
    PROJECT_ROLE_ADMIN -> stringResource(R.string.project_access_admin)
    PROJECT_ROLE_USE -> stringResource(R.string.project_access_member)
    else -> role
}
