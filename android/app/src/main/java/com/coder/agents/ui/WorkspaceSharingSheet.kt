package com.coder.agents.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ShareOption
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.WORKSPACE_ROLE_ADMIN
import com.coder.agents.workspaces.WORKSPACE_ROLE_USE
import com.coder.agents.workspaces.WorkspaceShare
import com.coder.agents.workspaces.WorkspaceSharingModel
import com.coder.agents.workspaces.workspaceRoles
import kotlinx.coroutines.launch

// "Workspace sharing" (ShareButton.tsx, DECISIONS P23).
@Composable
internal fun WorkspaceSharingSheet(model: WorkspaceSharingModel, onDismiss: () -> Unit) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var attempt by remember { mutableIntStateOf(0) }
    var picking by remember { mutableStateOf(false) }
    LaunchedEffect(lifecycle, model, attempt) { lifecycle.repeatOnStart { model.load() } }
    val title = stringResource(R.string.ws_sharing_title)
    AgentSheet(onDismissRequest = onDismiss, skipPartiallyExpanded = false, modifier = Modifier.semantics { paneTitle = title }) {
        Text(title, Modifier.padding(start = 20.dp, end = 20.dp, bottom = 12.dp).semantics { heading() }, style = CoderTheme.type.heading)
        val change = model.changed?.let { changeText(it) }
        // Tells TalkBack what the web's toast shows.
        Box(Modifier.size(1.dp).semantics {
            liveRegion = LiveRegionMode.Polite
            if (change != null) contentDescription = change
        })
        Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())
            .padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            val failure = model.failure
            when {
                model.allowed == false -> SharingMessage(R.string.ws_sharing_disabled, R.string.ws_sharing_disabled_detail)
                model.allowed == true -> {
                    model.changeError?.let { SharingError(it) }
                    if (model.canManage) AddShare(model) { picking = true }
                    if (model.needsRestart) RestartWarning()
                    if (model.shares == null && failure != null) WorkspaceError(failure) { attempt++ }
                    else ShareList(model)
                }
                failure != null -> WorkspaceError(failure) { attempt++ }
                else -> SharingLoading()
            }
        }
    }
    if (picking) ShareTargetPicker(model) { picking = false }
}

@Composable
private fun AddShare(model: WorkspaceSharingModel, onPick: () -> Unit) {
    val scope = rememberCoroutineScope()
    val idle = model.pending == null
    SettingsGroup {
        Column(Modifier.padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ShareTargetButton(model.selection, enabled = idle, onClick = onPick)
            ChoiceField(stringResource(R.string.share_column_role), workspaceRoles, model.newRole, { roleLabel(it) },
                enabled = idle) { model.newRole = it }
            roleDescription(model.newRole)?.let {
                Text(it, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
            }
            Button(onClick = { scope.launch { model.add() } }, enabled = model.canAdd) {
                if (!idle && model.pending == model.selection?.id) CoderSpinner(label = null)
                else Text(stringResource(R.string.share_add))
            }
        }
    }
}

@Composable
private fun ShareList(model: WorkspaceSharingModel) {
    val colors = CoderTheme.colors
    val shares = model.shares ?: return SharingLoading()
    if (shares.isEmpty()) {
        return SharingMessage(R.string.share_empty_title, R.string.share_empty_message.takeIf { model.canManage })
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Text(stringResource(R.string.share_column_member), Modifier.weight(1f), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
            Text(stringResource(R.string.share_column_role), style = CoderTheme.type.bodySmall, color = colors.contentSecondary)
        }
        SettingsGroup {
            shares.forEachIndexed { index, share ->
                key(share.target.id) {
                    if (index > 0) HorizontalDivider(color = colors.borderDefault)
                    ShareRow(model, share)
                }
            }
        }
    }
}

@Composable
private fun ShareRow(model: WorkspaceSharingModel, share: WorkspaceShare) {
    val scope = rememberCoroutineScope()
    val target = share.target
    val subtitle = when (target) {
        is ShareOption.Group -> groupSubtitle(target.group)
        is ShareOption.User -> target.member.name
    }
    AccessRow(target.title, subtitle, group = target is ShareOption.Group, avatar = target.avatarUrl, saving = model.pending == target.id) {
        val role = roleLabel(share.role)
        when {
            model.canManage -> RoleMenu(share.role, workspaceRoles, { roleLabel(it) },
                stringResource(R.string.ws_sharing_role_for, target.title, role), enabled = model.pending == null,
                onRole = { scope.launch { model.setRole(share, it) } }, onRemove = { scope.launch { model.remove(share) } },
                description = { roleDescription(it) })
            role.isNotEmpty() -> AccessBadge(role)
        }
    }
}

@Composable
private fun RestartWarning() {
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp), tint = CoderTheme.colors.contentWarning)
        Text(stringResource(R.string.ws_sharing_restart), style = CoderTheme.type.bodySmall)
    }
}

@Composable
private fun SharingMessage(title: Int, detail: Int?) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(title), style = CoderTheme.type.listTitle)
        if (detail != null) Text(stringResource(detail), style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    }
}

@Composable
private fun SharingError(error: Exception) {
    val http = error as? HttpFailure
    Box(Modifier.padding(horizontal = 4.dp).semantics { liveRegion = LiveRegionMode.Assertive }) {
        ErrorLines(http?.apiMessage?.ifBlank { null } ?: stringResource(R.string.share_failed), http?.detail)
    }
}

@Composable
private fun SharingLoading() {
    Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
}

@Composable
private fun changeText(change: WorkspaceSharingModel.Change): String = when (val target = change.target) {
    is ShareOption.Group -> when {
        change.role.isEmpty() -> stringResource(R.string.ws_sharing_removed_group, target.group.name)
        change.added -> stringResource(R.string.ws_sharing_added_group, target.group.name)
        else -> stringResource(R.string.ws_sharing_updated_group, change.role)
    }
    is ShareOption.User -> stringResource(when {
        change.role.isEmpty() -> R.string.ws_sharing_removed_user
        change.added -> R.string.ws_sharing_added_user
        else -> R.string.ws_sharing_updated_user
    }, target.title)
}

@Composable
private fun roleLabel(role: String): String = when (role) {
    WORKSPACE_ROLE_USE -> stringResource(R.string.ws_sharing_role_use)
    WORKSPACE_ROLE_ADMIN -> stringResource(R.string.ws_sharing_role_admin)
    else -> role
}

@Composable
private fun roleDescription(role: String): String? = when (role) {
    WORKSPACE_ROLE_USE -> stringResource(R.string.ws_sharing_role_use_detail)
    WORKSPACE_ROLE_ADMIN -> stringResource(R.string.ws_sharing_role_admin_detail)
    else -> null
}
