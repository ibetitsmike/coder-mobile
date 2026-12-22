package com.coder.agents.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.workspaces.Workspace
import java.time.Instant
import okhttp3.HttpUrl.Companion.toHttpUrl

// WorkspaceDeleteDialog.tsx and DeleteConfirmationField.tsx. The name must
// match exactly. A mismatch shows once the keyboard's Done is pressed.
@Composable
internal fun DeleteWorkspaceDialog(row: Workspace, canOrphan: Boolean, now: Instant, dismiss: () -> Unit,
    confirm: (orphan: Boolean) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var typed by rememberSaveable { mutableStateOf("") }
    var orphan by rememberSaveable { mutableStateOf(false) }
    var rejected by rememberSaveable { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val submit = { if (typed == row.name) confirm(orphan && canOrphan) else rejected = typed.isNotEmpty() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    AlertDialog(
        onDismissRequest = dismiss,
        modifier = Modifier.imePadding(),
        properties = DialogProperties(decorFitsSystemWindows = false),
        title = { Text(stringResource(R.string.ws_delete_title), style = type.heading) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth().border(1.dp, colors.borderDefault, RoundedCornerShape(8.dp)).padding(12.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(row.name, color = colors.contentPrimary, style = type.listTitle)
                        Text(stringResource(R.string.ws_delete_entity), color = colors.contentSecondary, style = type.caption)
                    }
                    row.created?.let {
                        Column(horizontalAlignment = Alignment.End) {
                            Text(relativeTime(it, now), color = colors.contentPrimary, style = type.caption)
                            Text(stringResource(R.string.ws_delete_created), color = colors.contentSecondary, style = type.caption)
                        }
                    }
                }
                Text(stringResource(R.string.ws_delete_irreversible), style = type.body)
                Text(stringResource(R.string.ws_delete_type, row.name), style = type.body)
                OutlinedTextField(
                    typed, { typed = it; rejected = false }, Modifier.fillMaxWidth().focusRequester(focus),
                    textStyle = type.body, singleLine = true, isError = rejected,
                    label = { Text(stringResource(R.string.ws_delete_name)) },
                    supportingText = if (!rejected) null else {
                        { Text(stringResource(R.string.ws_delete_mismatch, typed), Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
                    },
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
                )
                if (canOrphan) OrphanOption(orphan) { orphan = it }
            }
        },
        confirmButton = {
            TextButton(onClick = submit, enabled = typed == row.name,
                colors = ButtonDefaults.textButtonColors(contentColor = colors.contentDestructive)) {
                Text(stringResource(R.string.ws_delete))
            }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
private fun OrphanOption(checked: Boolean, onChange: (Boolean) -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val context = LocalContext.current
    val shape = RoundedCornerShape(8.dp)
    Column(Modifier.fillMaxWidth().background(colors.badgeOrangeSurface, shape).border(1.dp, colors.badgeOrangeBorder, shape)) {
        Row(Modifier.toggleable(checked, role = Role.Checkbox, onValueChange = onChange).padding(12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Checkbox(checked, onCheckedChange = null)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.ws_delete_orphan), color = colors.contentWarning, style = type.listTitle)
                Text(stringResource(R.string.ws_delete_orphan_detail), color = colors.contentSecondary, style = type.caption)
            }
        }
        TextButton(onClick = {
            context.openWebLink("https://coder.com/docs/workspaces/workspace-management#workspace-resources".toHttpUrl())
        }, Modifier.padding(start = 36.dp)) { Text(stringResource(R.string.ws_delete_orphan_docs)) }
    }
}
