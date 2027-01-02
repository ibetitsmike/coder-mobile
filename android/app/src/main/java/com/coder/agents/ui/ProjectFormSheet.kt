package com.coder.agents.ui

import android.content.Context
import android.graphics.Paint
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import com.coder.agents.R
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.EmojiPickerModel
import com.coder.agents.chats.ProjectForm
import com.coder.agents.chats.ProjectFormSource
import com.coder.agents.chats.SkinTone
import com.coder.agents.chats.decodeEmojiData
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.wire.Organization
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// "Create a project" and "Edit project" (docs/06 section 7.4). The form
// keeps its edits across rotation through the caller's rememberSaveable.
@Composable
internal fun ProjectFormSheet(
    model: ProjectForm,
    onSaved: (ChatProject) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val title = stringResource(if (model.isCreate) R.string.projects_form_create_title
        else R.string.projects_form_edit_title)
    val nameLabel = stringResource(if (model.isCreate) R.string.projects_form_name_create
        else R.string.projects_form_name_edit)
    val submitLabel = stringResource(if (model.isCreate) R.string.projects_form_create
        else R.string.projects_form_save)
    val descriptionLabel = stringResource(R.string.projects_form_description)
    val iconLabel = stringResource(R.string.projects_form_icon)
    val iconPlaceholder = stringResource(R.string.projects_form_icon_placeholder)
    val pickLabel = stringResource(R.string.projects_form_icon_pick_a11y)
    val genericFailure = stringResource(R.string.projects_form_failed)
    val focus = remember { FocusRequester() }
    var nameHadFocus by remember { mutableStateOf(false) }
    var descriptionHadFocus by remember { mutableStateOf(false) }
    var iconHadFocus by remember { mutableStateOf(false) }

    // The picker data loads on the first Emoji tap, so the form never reads it.
    var picker by remember { mutableStateOf<EmojiPickerModel?>(null) }
    var showPicker by remember { mutableStateOf(false) }
    val prefs = remember { context.getSharedPreferences("emoji-picker", Context.MODE_PRIVATE) }
    fun openPicker() {
        picker?.let {
            showPicker = true
            return
        }
        scope.launch {
            try {
                val data = withContext(Dispatchers.Default) {
                    val body = context.assets.open("EmojiPickerData.json").use { bytes ->
                        bytes.readBytes().toString(Charsets.UTF_8)
                    }
                    decodeEmojiData(body).drawable { glyph -> Paint().hasGlyph(glyph) }
                }
                val tone = SkinTone.of(prefs.getString("skinTone", null)) ?: SkinTone.None
                picker = EmojiPickerModel(data, tone) { next ->
                    prefs.edit { putString("skinTone", next.raw) }
                }
                showPicker = true
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // The next tap tries again; the field keeps its text input.
            }
        }
    }

    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    // Unsaved edits keep the sheet open behind the confirmation.
    fun canClose(): Boolean {
        if (model.saving) return false
        if (model.isDirty) confirmDiscard = true
        return !confirmDiscard
    }
    AgentSheet(onDismiss, Modifier.semantics { paneTitle = title }, canHide = ::canClose) {
        SheetForm({
            Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 24.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton({ if (canClose()) onDismiss() }, enabled = !model.saving) { Text(stringResource(android.R.string.cancel), style = type.button) }
                Spacer(Modifier.weight(1f))
                Button(
                    onClick = {
                        scope.launch {
                            model.submit()?.let {
                                onSaved(it)
                                onDismiss()
                            }
                        }
                    },
                    enabled = model.canSave,
                ) { if (model.saving) CoderSpinner() else Text(submitLabel, style = type.button) }
            }
        }) {
            Column(Modifier.weight(1f, fill = false).fillMaxWidth().verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(title, Modifier.semantics { heading() }, style = type.heading)
                LaunchedEffect(Unit) { if (model.isCreate) focus.requestFocus() }
                OutlinedTextField(
                    model.name,
                    onValueChange = { model.name = it },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).focusRequester(focus)
                        .onFocusChanged {
                            if (nameHadFocus && !it.isFocused) model.touch(ProjectForm.Field.Name)
                            nameHadFocus = it.isFocused
                        },
                    enabled = !model.saving,
                    singleLine = true,
                    label = { Text(nameLabel) },
                    textStyle = type.body,
                    shape = RoundedCornerShape(12.dp),
                    colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl,
                        focusedBorderColor = colors.contentLink, focusedLabelColor = colors.contentLink),
                )
                FieldNote(model, ProjectForm.Field.Name)
                OutlinedTextField(
                    model.description,
                    onValueChange = { model.description = it },
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .onFocusChanged {
                            if (descriptionHadFocus && !it.isFocused) model.touch(ProjectForm.Field.Description)
                            descriptionHadFocus = it.isFocused
                        },
                    enabled = !model.saving,
                    minLines = 3,
                    label = { Text(descriptionLabel) },
                    textStyle = type.body,
                    shape = RoundedCornerShape(12.dp),
                    colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl,
                        focusedBorderColor = colors.contentLink, focusedLabelColor = colors.contentLink),
                )
                FieldNote(model, ProjectForm.Field.Description)
                if (model.isCreate) {
                    ChoiceField(
                        label = stringResource(R.string.projects_form_organization),
                        options = model.organizations,
                        current = model.selectedOrganization,
                        text = { it.name },
                        enabled = !model.saving && model.organizations.isNotEmpty(),
                        onSelect = { organization ->
                            model.organizationID = organization.id
                            model.touch(ProjectForm.Field.Organization)
                        },
                    )
                    when (val problem = model.problem(ProjectForm.Field.Organization)) {
                        is ProjectForm.Problem.Required -> Note(stringResource(R.string.projects_form_organization_required), error = true)
                        is ProjectForm.Problem.Unavailable -> Note(stringResource(R.string.projects_form_organization_unavailable), error = true)
                        is ProjectForm.Problem.Api -> Note(problem.message, error = true)
                        else -> when (val help = model.organizationHelp) {
                            ProjectForm.OrganizationHelp.NoneAvailable ->
                                Note(stringResource(R.string.projects_form_organization_none), error = false)
                            ProjectForm.OrganizationHelp.Vanished ->
                                Note(stringResource(R.string.projects_form_organization_vanished), error = false)
                            else -> {}
                        }
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(
                        model.icon,
                        onValueChange = { model.icon = it },
                        modifier = Modifier.weight(1f).heightIn(min = 48.dp)
                            .onFocusChanged {
                                if (iconHadFocus && !it.isFocused) model.touch(ProjectForm.Field.Icon)
                                iconHadFocus = it.isFocused
                            },
                        enabled = !model.saving,
                        singleLine = true,
                        label = { Text(iconLabel) },
                        placeholder = { Text(iconPlaceholder, style = type.bodySmall, color = colors.contentSecondary) },
                        textStyle = type.body,
                        shape = RoundedCornerShape(12.dp),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Uri, capitalization = KeyboardCapitalization.None,
                            autoCorrectEnabled = false,
                        ),
                        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl,
                            focusedBorderColor = colors.contentLink, focusedLabelColor = colors.contentLink),
                    )
                    IconTile(model.name, model.icon.ifBlank { null }, size = 28.dp)
                    TextButton(onClick = { openPicker() }, Modifier.heightIn(min = 48.dp),
                        enabled = !model.saving) {
                        Text(stringResource(R.string.projects_form_icon_pick), Modifier.semantics { contentDescription = pickLabel },
                            style = type.body, maxLines = 1)
                    }
                }
                FieldNote(model, ProjectForm.Field.Icon)
                model.alert?.let { (message, detail) ->
                    Column {
                        Text(message ?: genericFailure, style = type.body, color = colors.contentDestructive)
                        detail?.let { Text(it, style = type.caption, color = colors.contentSecondary) }
                    }
                }
            }
        }
        picker?.let { data ->
            if (showPicker) {
                EmojiPickerSheet(data, onPick = { value ->
                    model.pickIcon(value)
                    showPicker = false
                }, onDismiss = { showPicker = false })
            }
        }
    }
    if (confirmDiscard) DiscardDialog(onDiscard = onDismiss) { confirmDiscard = false }
}

// A field's error, else its length counter. iOS attaches both under the
// field (fieldFooter, ProjectFormSheet.swift).
@Composable
private fun FieldNote(model: ProjectForm, field: ProjectForm.Field) {
    val length = model.counter(field)
    when (val problem = model.problem(field)) {
        null -> length?.let { (count, max) ->
            Note(stringResource(R.string.projects_form_length_counter, max, count, max), error = false)
        }
        is ProjectForm.Problem.Required -> Note(
            stringResource(if (field == ProjectForm.Field.Name) R.string.projects_form_name_required
                else R.string.projects_form_organization_required), error = true)
        is ProjectForm.Problem.TooLong -> Note(
            stringResource(tooLongResource(field), problem.max), error = true)
        is ProjectForm.Problem.Api -> Note(problem.message, error = true)
        else -> {}
    }
}

@Composable
private fun tooLongResource(field: ProjectForm.Field): Int = when (field) {
    ProjectForm.Field.Name -> R.string.projects_form_name_too_long
    ProjectForm.Field.Description -> R.string.projects_form_description_too_long
    else -> R.string.projects_form_icon_too_long
}

@Composable
private fun Note(text: String, error: Boolean) {
    Text(text, style = CoderTheme.type.bodySmall,
        color = if (error) CoderTheme.colors.contentDestructive else CoderTheme.colors.contentSecondary)
}

// A form the caller keeps in rememberSaveable: the edits survive rotation
// and a process restore until the form saves or the caller drops it.
internal fun ProjectForm.Companion.saver(
    source: ProjectFormSource,
    edit: ChatProject?,
    organizations: List<Organization>,
): Saver<ProjectForm, List<Any?>> = Saver(
    save = { form -> form.savedState },
    restore = { saved ->
        ProjectForm(source, edit, organizations).apply {
            restore(
                saved[0] as String,
                saved[1] as String,
                saved[2] as String,
                saved[3] as String,
                (saved[4] as? List<*>).orEmpty().mapNotNull { value ->
                    (value as? String)?.let { name ->
                        ProjectForm.Field.entries.firstOrNull { it.name == name }
                    }
                }.toSet(),
            )
        }
    },
)
