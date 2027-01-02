package com.coder.agents.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ProjectInstructionsDrafts
import com.coder.agents.chats.ProjectInstructionsEditor
import com.coder.agents.chats.ProjectInstructionsModel
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.countServerInvisibleCharacters
import kotlinx.coroutines.launch

// The instructions of a project (docs/06 section 7.6): the editor, or the text
// for people who cannot edit it.
@Composable
internal fun ProjectInstructionsScreen(model: ProjectInstructionsModel, drafts: ProjectInstructionsDrafts, onBack: () -> Unit) {
    val scope = rememberCoroutineScope()
    val saved = model.saved
    if (saved != null && model.project.update) {
        InstructionsEditor(model, drafts, onBack)
        return
    }
    BackHandler(onBack = onBack)
    SettingsPage(R.string.project_instructions, onBack) {
        when {
            saved != null -> SelectionContainer {
                Text(saved.ifEmpty { stringResource(R.string.project_instructions_empty_reader) }, style = CoderTheme.type.body)
            }
            model.failed -> SettingsLoadError { scope.launch { model.load() } }
            else -> Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
        }
    }
}

@Composable
private fun InstructionsEditor(model: ProjectInstructionsModel, drafts: ProjectInstructionsDrafts, onBack: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val editor = rememberSaveable(model, saver = ProjectInstructionsEditor.saver(model)) { drafts.open(model) }
    DisposableEffect(editor) { onDispose { drafts.keep(model.project.id, editor) } }
    fun drop() {
        editor.loadLatest()
        onBack()
    }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    var confirmDelete by rememberSaveable { mutableStateOf(false) }
    fun close() {
        when {
            editor.busy -> Unit
            editor.dirty -> confirmDiscard = true
            else -> onBack()
        }
    }
    BackHandler(onBack = ::close)
    SettingsPage(if (editor.isEditing) R.string.project_instructions_edit else R.string.project_instructions_create, ::close,
        actions = {
            Button(onClick = { scope.launch { if (editor.save()) onBack() } }, Modifier.padding(end = 8.dp), enabled = editor.canSave) {
                if (editor.saving) CoderSpinner(label = null) else Text(stringResource(R.string.project_skills_editor_save))
            }
        }) {
        Text(stringResource(R.string.project_instructions_description), style = type.bodySmall, color = colors.contentSecondary)
        val label = stringResource(R.string.project_instructions)
        val focus = remember { FocusRequester() }
        // Focus puts the cursor at the start, so existing text waits for a tap.
        LaunchedEffect(Unit) { if (editor.draft.isEmpty()) focus.requestFocus() }
        OutlinedTextField(
            editor.draft,
            onValueChange = editor::edit,
            modifier = Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = label },
            readOnly = editor.busy,
            minLines = 6,
            placeholder = { Text(stringResource(R.string.project_instructions_placeholder)) },
            textStyle = type.body,
        )
        if (editor.conflict) {
            Text(stringResource(R.string.project_instructions_conflict), style = type.bodySmall, color = colors.contentWarning)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(editor::keepDraft, enabled = !editor.busy) {
                    Text(stringResource(R.string.project_instructions_keep_draft))
                }
                Button(editor::loadLatest, enabled = !editor.busy) {
                    Text(stringResource(R.string.project_instructions_load_latest))
                }
            }
        }
        val invisible = countServerInvisibleCharacters(editor.draft)
        if (invisible > 0) Text(pluralStringResource(R.plurals.project_instructions_invisible, invisible, invisible),
            style = type.bodySmall, color = colors.contentWarning)
        editor.saveError?.let { InstructionsError(it, R.string.project_instructions_save_failed) }
        editor.deleteError?.let { InstructionsError(it, R.string.project_instructions_delete_failed) }
        if (editor.isEditing) TextButton(onClick = { confirmDelete = true }, enabled = editor.canDelete) {
            if (editor.deleting) CoderSpinner(label = null)
            else Text(stringResource(R.string.project_instructions_delete_confirm),
                color = if (editor.canDelete) colors.contentDestructive else colors.contentSecondary)
        }
    }
    if (confirmDiscard) DiscardDialog(onDiscard = ::drop) { confirmDiscard = false }
    // The confirmation would hide a conflict's warning.
    if (confirmDelete && editor.canDelete) AlertDialog(
        onDismissRequest = { confirmDelete = false },
        title = { Text(stringResource(R.string.project_instructions_delete_title), style = type.heading) },
        text = { Text(stringResource(R.string.project_instructions_delete_message), style = type.body) },
        confirmButton = {
            TextButton(onClick = {
                confirmDelete = false
                scope.launch { if (editor.delete()) drop() }
            }) { Text(stringResource(R.string.project_instructions_delete_confirm), color = colors.contentDestructive) }
        },
        dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
private fun InstructionsError(error: Exception, fallback: Int) {
    val http = error as? HttpFailure
    ErrorLines(http?.apiMessage?.ifBlank { null } ?: stringResource(fallback), http?.detail)
}
