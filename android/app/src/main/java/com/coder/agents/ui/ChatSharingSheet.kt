package com.coder.agents.ui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.AclChange
import com.coder.agents.chats.ChatAclGroup
import com.coder.agents.chats.ChatSharingModel
import com.coder.agents.chats.ShareOption
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.launch

// The "Chat sharing" sheet (docs/06 section 6.2). One model per open, so
// selections and errors never carry over (ChatSharingPopover.tsx:84-93).
@Composable
internal fun ChatSharingSheet(
    model: ChatSharingModel,
    onDismiss: () -> Unit,
    notify: (Int) -> Unit,
    onChanged: () -> Unit = {},
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val title = stringResource(R.string.share_title)
    LaunchedEffect(model.attempt) { model.load() }
    AgentSheet(onDismissRequest = onDismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        var picker by remember { mutableStateOf(false) }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 12.dp)) {
            Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 12.dp, top = 4.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f).semantics { heading() }, style = CoderTheme.type.heading)
                // {origin}/agents/{chatId} copied to the clipboard; the label
                // switches to Copied until the next interaction (:167-181).
                TextButton(onClick = {
                    val link = model.link().toString()
                    context.getSystemService(ClipboardManager::class.java)
                        .setPrimaryClip(ClipData.newPlainText(title, link))
                    model.markCopied()
                }) {
                    Icon(painterResource(if (model.copied) R.drawable.ic_check else R.drawable.ic_external),
                        null, Modifier.size(16.dp), tint = CoderTheme.colors.contentSecondary)
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(if (model.copied) R.string.share_copied else R.string.share_copy_link))
                }
            }
            model.failure?.let { failure -> FailureRow(failure, retryable = model.acl == null) { model.retry() } }
            HorizontalDivider(color = CoderTheme.colors.borderDefault)
            val selection = model.selection
            Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 12.dp, top = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                // The add row: the picker opens on the selection row, and Add
                // member waits for a selection while a change saves (:103-124, :334-346).
                OutlinedButton(onClick = {
                    model.resetCopied()
                    picker = true
                }, enabled = !model.mutating,
                    modifier = Modifier.weight(1f, fill = false),
                    shape = RoundedCornerShape(20.dp),
                    border = BorderStroke(1.dp, CoderTheme.colors.borderDefault),
                    colors = ButtonDefaults.outlinedButtonColors(
                        containerColor = CoderTheme.colors.surfaceSecondary,
                        contentColor = CoderTheme.colors.contentPrimary),
                    contentPadding = PaddingValues(start = 10.dp, end = 12.dp, top = 6.dp, bottom = 6.dp)) {
                    Icon(painterResource(R.drawable.ic_person), null, Modifier.size(18.dp),
                        tint = CoderTheme.colors.contentSecondary)
                    Spacer(Modifier.width(6.dp))
                    val selectionLabel = selection?.title ?: stringResource(R.string.share_placeholder)
                    Text(selectionLabel,
                        Modifier.clearAndSetSemantics { contentDescription = selectionLabel },
                        style = CoderTheme.type.listSupporting,
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
                TextButton(onClick = {
                    val edit = when (selection) {
                        null -> return@TextButton
                        is ShareOption.Group -> AclChange.Group(selection.id, read = true)
                        is ShareOption.User -> AclChange.User(selection.id, read = true)
                    }
                    model.resetCopied()
                    val message = if (edit is AclChange.Group) R.string.share_added_group else R.string.share_added_member
                    model.change(edit, scope) {
                        model.selection = null
                        onChanged()
                        notify(message)
                    }
                }, enabled = model.canAdd) {
                    Text(stringResource(R.string.share_add))
                    if (model.mutating) {
                        Spacer(Modifier.width(8.dp))
                        CoderSpinner(size = 16.dp, label = null)
                    }
                }
            }
            when {
                model.pending -> Row(Modifier.padding(24.dp), horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    CoderSpinner(label = null)
                    Text(stringResource(R.string.share_loading), style = CoderTheme.type.body,
                        color = CoderTheme.colors.contentSecondary)
                }
                model.isEmpty -> Column(Modifier.padding(horizontal = 24.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(stringResource(R.string.share_empty_title), style = CoderTheme.type.listTitle)
                    Text(stringResource(R.string.share_empty_message), style = CoderTheme.type.bodySmall,
                        color = CoderTheme.colors.contentSecondary)
                }
                else -> {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp)) {
                        Text(stringResource(R.string.share_column_member), Modifier.weight(1f),
                            style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                        Text(stringResource(R.string.share_column_role), style = CoderTheme.type.bodySmall,
                            color = CoderTheme.colors.contentSecondary)
                    }
                    model.groups.forEach { group ->
                        ShareEntry(groupTitle(group), groupSubtitle(group), groupIcon = true, enabled = !model.mutating) {
                            model.resetCopied()
                            val message = R.string.share_removed_group
                            model.change(AclChange.Group(group.id, read = false), scope) {
                                onChanged()
                                notify(message)
                            }
                        }
                    }
                    model.users.forEach { user ->
                        ShareEntry(user.username, user.name, groupIcon = false, enabled = !model.mutating) {
                            model.resetCopied()
                            val message = R.string.share_removed_member
                            model.change(AclChange.User(user.id, read = false), scope) {
                                onChanged()
                                notify(message)
                            }
                        }
                    }
                }
            }
        }
        if (picker) ShareTargetPicker(model, onDismiss = { picker = false })
    }
}

// A group row shows display_name or name, with the member count or the
// everyone subtitle (ChatSharingPopover.tsx:130-157).
internal fun groupTitle(group: ChatAclGroup) = group.displayName.ifBlank { group.name }

@Composable
private fun groupSubtitle(group: ChatAclGroup): String = when {
    group.id == group.organizationId -> stringResource(R.string.share_group_everyone)
    group.totalMemberCount == 1 -> stringResource(R.string.share_group_one_member)
    else -> stringResource(R.string.share_group_members, group.totalMemberCount)
}

@Composable
private fun shareSubtitle(option: ShareOption): String? = when (option) {
    is ShareOption.Group -> pickerSubtitle(option.group)
    is ShareOption.User -> option.member.email
}

@Composable
private fun pickerSubtitle(group: com.coder.agents.chats.ShareGroup): String = when {
    group.id == group.organizationId -> stringResource(R.string.share_group_everyone)
    group.totalMemberCount == 1 -> stringResource(R.string.share_group_one_member)
    else -> stringResource(R.string.share_group_members, group.totalMemberCount)
}

@Composable
private fun ShareEntry(title: String, subtitle: String?, groupIcon: Boolean, enabled: Boolean, remove: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 24.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(painterResource(if (groupIcon) R.drawable.ic_shared else R.drawable.ic_person), null,
            Modifier.size(24.dp), tint = CoderTheme.colors.contentSecondary)
        Column(Modifier.weight(1f)) {
            Text(title, style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!subtitle.isNullOrEmpty()) Text(subtitle, style = CoderTheme.type.bodySmall,
                color = CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Surface(shape = RoundedCornerShape(10.dp), color = CoderTheme.colors.surfaceTertiary) {
            Text(stringResource(R.string.share_role_read), Modifier.padding(horizontal = 8.dp, vertical = 2.dp),
                style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        // The row's only menu item is Remove (:70-94).
        val menuLabel = stringResource(R.string.share_open_menu)
        TextButton(onClick = remove, enabled = enabled,
            modifier = Modifier.semantics { contentDescription = menuLabel }.clearAndSetSemantics {}) {
            Icon(painterResource(R.drawable.ic_more), null, Modifier.size(20.dp),
                tint = CoderTheme.colors.contentSecondary)
        }
    }
}

@Composable
private fun FailureRow(failure: Exception, retryable: Boolean, retry: () -> Unit) {
    val resources = LocalResources.current
    val message = (failure as? HttpFailure)?.apiMessage ?: resources.getString(R.string.share_failed)
    Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_error), null, Modifier.size(20.dp),
                tint = CoderTheme.colors.contentDestructive)
            Text(message, style = CoderTheme.type.body, color = CoderTheme.colors.contentPrimary)
        }
        if (retryable) TextButton(onClick = retry, Modifier.padding(top = 4.dp)) {
            Text(stringResource(R.string.chat_retry))
        }
    }
}

// The user-or-group picker as its own sheet (UserOrGroupAutocomplete.tsx,
// docs/06 section 6.3). It loads the directory on open and leaves out the
// ACL entries and the current user; a failed load retries on reopen.
@Composable
internal fun ShareTargetPicker(model: ChatSharingModel, onDismiss: () -> Unit) {
    val title = stringResource(R.string.share_add)
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) { model.loadOptions() }
    AgentSheet(onDismissRequest = onDismiss, skipPartiallyExpanded = false,
        modifier = Modifier.semantics { paneTitle = title }) {
        var query by remember { mutableStateOf("") }
        Column(Modifier.fillMaxWidth().padding(bottom = 12.dp)) {
            Text(title, Modifier.padding(horizontal = 24.dp).semantics { heading() }, style = CoderTheme.type.heading)
            model.directoryFailure?.let { failure -> FailureRow(failure, retryable = true) { attempt++ } }
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                singleLine = true, placeholder = { Text(stringResource(R.string.share_placeholder)) },
                textStyle = CoderTheme.type.body,
                shape = RoundedCornerShape(12.dp),
                colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = CoderTheme.colors.borderControl,
                    focusedBorderColor = CoderTheme.colors.contentLink, focusedLabelColor = CoderTheme.colors.contentLink))
            val options = model.options(query)
            LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(vertical = 8.dp)) {
                when {
                    model.directory == null && model.directoryFailure == null -> item {
                        Row(Modifier.fillMaxWidth().padding(24.dp)) { CoderSpinner(label = null) }
                    }
                    options.isEmpty() -> item {
                        Text(stringResource(R.string.share_no_results), Modifier.padding(horizontal = 24.dp),
                            style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
                    }
                }
                items(options, key = { "${if (it is ShareOption.Group) "group" else "user"}-${it.id}" }) { option ->
                    val selected = when (val current = model.selection) {
                        null -> false
                        is ShareOption.Group -> option is ShareOption.Group && option.id == current.id
                        is ShareOption.User -> option is ShareOption.User && option.id == current.id
                    }
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .selectable(selected = selected, role = Role.RadioButton, onClick = {
                            model.selection = option
                            onDismiss()
                        }).padding(horizontal = 24.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        Icon(painterResource(if (option is ShareOption.Group) R.drawable.ic_shared else R.drawable.ic_person),
                            null, Modifier.size(24.dp), tint = CoderTheme.colors.contentSecondary)
                        Column(Modifier.weight(1f)) {
                            Text(option.title, style = CoderTheme.type.listTitle,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            val subtitle = shareSubtitle(option)
                            if (!subtitle.isNullOrEmpty()) Text(subtitle, style = CoderTheme.type.bodySmall,
                                color = CoderTheme.colors.contentSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        if (selected) Icon(painterResource(R.drawable.ic_check), null,
                            tint = CoderTheme.colors.contentLink)
                    }
                }
            }
        }
    }
}
