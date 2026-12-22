package com.coder.agents.ui

import android.content.ActivityNotFoundException
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ProjectSkill
import com.coder.agents.chats.SKILL_MAX_SIZE_BYTES
import com.coder.agents.chats.SkillMarkdownException
import com.coder.agents.chats.formatKiB
import com.coder.agents.conversation.readBounded
import com.coder.agents.ui.ProjectSkillEditor.Field
import com.coder.agents.ui.ProjectSkillEditor.ImportStatus
import com.coder.agents.ui.ProjectSkillEditor.Problem
import com.coder.agents.ui.ProjectSkillsModel.Kind
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The pushed screen (iOS's SkillsListScreen): the list, New for editors, and
// the editor sheet. The model comes from the project page's Skills row.
@Composable
internal fun ProjectSkillsScreen(model: ProjectSkillsModel, onBack: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    var now by remember { mutableStateOf(Instant.now()) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnStart(model.onExpired) {
            while (true) {
                now = Instant.now()
                delay(30_000)
            }
        }
    }
    LaunchedEffect(model) { model.load() }
    var creating by rememberSaveable { mutableStateOf(false) }
    var editing by rememberSaveable { mutableStateOf<String?>(null) }
    var removing by rememberSaveable { mutableStateOf<String?>(null) }

    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize()) {
        SettingsPage(R.string.project_skills_title, onBack) {
            Text(stringResource(R.string.project_skills_description), style = type.bodySmall, color = colors.contentSecondary)
            if (model.atLimit && model.canEdit) {
                Text(stringResource(R.string.project_skills_limit), style = type.bodySmall, color = colors.contentWarning)
            }
            val skills = model.skills
            if (model.canEdit && !skills.isNullOrEmpty()) NewSkillButton(model.canCreate) { creating = true }
            when {
                model.failed -> SettingsLoadError { scope.launch { model.load() } }
                skills == null -> Box(Modifier.fillMaxWidth().padding(vertical = 32.dp),
                    contentAlignment = Alignment.Center) { CoderSpinner() }
                skills.isEmpty() -> {
                    Text(stringResource(if (model.canEdit) R.string.project_skills_empty_editor
                        else R.string.project_skills_empty_readonly), style = type.bodySmall, color = colors.contentSecondary)
                    if (model.canEdit) NewSkillButton(model.canCreate) { creating = true }
                }
                else -> SettingsGroup {
                    skills.forEachIndexed { index, skill ->
                        key(skill.id) {
                            if (index > 0) HorizontalDivider(color = colors.borderDefault)
                            SkillRow(model, skill, now, scope, onOpen = { editing = skill.name }, onRemove = { removing = skill.name })
                        }
                    }
                }
            }
        }
        model.notice?.let { notice -> NoticeSnackbar(notice, model::clearNotice) }
    }
    if (creating) SkillEditorSheet(model, null) { creating = false }
    editing?.let { name -> SkillEditorSheet(model, name) { editing = null } }
    removing?.let { name -> DeleteSkillDialog(model, name) { removing = null } }
}

@Composable
private fun NewSkillButton(enabled: Boolean, onClick: () -> Unit) {
    OutlinedButton(onClick, enabled = enabled) {
        Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(18.dp))
        Text(stringResource(R.string.project_skills_editor_new), Modifier.padding(start = 8.dp))
    }
}

@Composable
private fun DeleteSkillDialog(model: ProjectSkillsModel, name: String, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    fun close() {
        if (model.deleting) return
        model.clearDeleteError()
        onClose()
    }
    AlertDialog(
        onDismissRequest = ::close,
        title = { Text(stringResource(R.string.skills_delete), style = type.heading) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.skills_confirm_delete, name), style = type.body)
                model.deleteError?.let { ErrorText(it, R.string.project_skills_error_delete) }
            }
        },
        confirmButton = {
            TextButton(enabled = !model.deleting, onClick = { scope.launch { if (model.remove(name)) onClose() } }) {
                Text(stringResource(R.string.skills_delete), color = colors.contentDestructive)
            }
        },
        dismissButton = {
            TextButton(::close, enabled = !model.deleting) { Text(stringResource(android.R.string.cancel)) }
        },
    )
}

@Composable
private fun SkillRow(
    model: ProjectSkillsModel,
    skill: ProjectSkill,
    now: Instant,
    scope: CoroutineScope,
    onOpen: () -> Unit,
    onRemove: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val download = LocalAttachmentDownload.current
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(
            Modifier.weight(1f).heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onOpen).padding(top = 8.dp, end = 12.dp, bottom = 8.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            // The badges wrap below a name that needs the full width.
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), itemVerticalAlignment = Alignment.CenterVertically) {
                Text(skill.name, style = type.listTitle,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (skill.action) SkillBadge(stringResource(R.string.project_skills_row_action))
                if (!skill.modelInvocable) SkillBadge(stringResource(R.string.project_skills_row_manual_only))
            }
            Text(skill.description.ifEmpty { stringResource(R.string.project_skills_row_no_description) },
                style = type.bodySmall, color = colors.contentSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
            skill.updatedAt?.let {
                Text(stringResource(R.string.project_skills_row_updated, relativeTime(it, now)),
                    style = type.caption, color = colors.contentSecondary)
            }
        }
        if (model.canEdit) {
            val label = stringResource(R.string.project_skills_row_enable, skill.name)
            Switch(
                model.isEnabled(skill),
                onCheckedChange = { scope.launch { model.setEnabled(skill, it) } },
                Modifier.semantics { contentDescription = label },
                enabled = !model.isPending(skill),
                colors = coderSwitchColors(),
            )
        } else {
            // A read-only viewer sees iOS's check or cross instead.
            val enabled = model.isEnabled(skill)
            Icon(
                painterResource(if (enabled) R.drawable.ic_check else R.drawable.ic_cross),
                stringResource(if (enabled) R.string.project_skills_row_enabled else R.string.project_skills_row_disabled),
                Modifier.size(18.dp),
                tint = if (enabled) colors.contentSuccess else colors.contentSecondary,
            )
        }
        var menu by remember { mutableStateOf(false) }
        Box {
            IconButton(onClick = { menu = true }, enabled = !model.downloading) {
                Icon(painterResource(R.drawable.ic_more), stringResource(R.string.action_more))
            }
            AgentMenu(menu, { menu = false }) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.skills_download)) },
                    enabled = download != null && !model.downloading,
                    onClick = {
                        menu = false
                        download?.let { save -> scope.launch { model.download(skill, save) } }
                    })
                DropdownMenuItem(
                    text = { Text(stringResource(
                        if (model.canEdit) R.string.project_skills_menu_edit else R.string.project_skills_menu_view)) },
                    onClick = {
                        menu = false
                        onOpen()
                    })
                if (model.canEdit) DropdownMenuItem(
                    text = { Text(stringResource(R.string.project_skills_menu_delete), color = colors.contentDestructive) },
                    onClick = {
                        menu = false
                        onRemove()
                    })
            }
        }
    }
}

@Composable
private fun SkillBadge(label: String) {
    val colors = CoderTheme.colors
    Text(
        label,
        Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(colors.surfaceSecondary, RoundedCornerShape(6.dp))
            .border(1.dp, colors.borderDefault, RoundedCornerShape(6.dp))
            .padding(horizontal = 6.dp, vertical = 4.dp),
        style = CoderTheme.type.caption,
        color = colors.contentSecondary,
    )
}

// The editor sheet. Actions sit at the top so they stay reachable while the
// keyboard is open, and the body scrolls under imePadding.
@Composable
private fun SkillEditorSheet(model: ProjectSkillsModel, name: String?, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val editor = rememberSaveable(model, name, saver = ProjectSkillEditor.saver(model, name)) { ProjectSkillEditor(model, name) }
    LaunchedEffect(editor) { editor.load() }
    var confirmDiscard by rememberSaveable { mutableStateOf(false) }
    // Unsaved edits keep the sheet open behind the confirmation.
    fun canClose(): Boolean {
        if (editor.saving) return false
        if (editor.dirty && !editor.isReadOnly) confirmDiscard = true
        return !confirmDiscard
    }
    AgentSheet(onDismissRequest = onClose, canHide = ::canClose) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TextButton(onClick = { if (canClose()) onClose() }, enabled = !editor.saving) {
                Text(stringResource(
                    if (editor.isReadOnly) R.string.project_skills_editor_close else R.string.project_skills_editor_cancel))
            }
            Spacer(Modifier.weight(1f))
            if (!editor.isReadOnly) Button(
                onClick = { scope.launch { if (editor.submit()) onClose() } },
                enabled = editor.canSave,
            ) {
                if (editor.saving) CoderSpinner(label = null) else Text(stringResource(R.string.project_skills_editor_save))
            }
        }
        Column(
            Modifier.weight(1f, fill = false).fillMaxWidth().imePadding()
                .verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            val title = when {
                editor.isCreate -> stringResource(R.string.project_skills_editor_new)
                editor.isReadOnly -> stringResource(R.string.project_skills_editor_view)
                else -> stringResource(R.string.project_skills_editor_edit)
            }
            Text(title, style = type.heading)
            Text(stringResource(R.string.project_skills_editor_description), style = type.bodySmall, color = colors.contentSecondary)
            editor.submitError?.let { error ->
                ErrorText(error, if (editor.isCreate) R.string.project_skills_error_create else R.string.project_skills_error_save)
            }
            val loadError = editor.loadError
            when {
                editor.hasOpened -> SkillEditorFields(editor)
                loadError != null -> {
                    ErrorText(loadError, R.string.project_skills_load_failed)
                    TextButton(onClick = { scope.launch { editor.load() } }) { Text(stringResource(R.string.chat_retry)) }
                }
                else -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp),
                    contentAlignment = Alignment.Center) { CoderSpinner() }
            }
        }
    }
    if (confirmDiscard) {
        AlertDialog(
            onDismissRequest = { confirmDiscard = false },
            title = { Text(stringResource(R.string.project_skills_discard_title), style = type.heading) },
            text = { Text(stringResource(R.string.project_skills_discard_message), style = type.body) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDiscard = false
                    onClose()
                }) { Text(stringResource(R.string.project_skills_discard_discard), color = colors.contentDestructive) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDiscard = false }) {
                    Text(stringResource(R.string.project_skills_discard_keep))
                }
            },
        )
    }
}

@Composable
private fun SkillEditorFields(editor: ProjectSkillEditor) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val values = editor.values
    if (!editor.isReadOnly) SkillImport(editor)
    OutlinedTextField(
        values.name,
        onValueChange = { editor.edit(Field.Name) { copy(name = it) } },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_name)) },
        placeholder = { Text(stringResource(R.string.project_skills_editor_name_placeholder)) },
        supportingText = { FieldNote(editor, Field.Name, stringResource(R.string.project_skills_editor_name_hint)) },
        textStyle = type.code,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false),
        isError = editor.problem(Field.Name) != null,
        readOnly = !editor.isCreate || !editor.canEdit,
    )
    OutlinedTextField(
        values.description,
        onValueChange = { editor.edit(Field.Description) { copy(description = it) } },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_description_label)) },
        placeholder = { Text(stringResource(R.string.project_skills_editor_description_placeholder)) },
        supportingText = editor.problem(Field.Description)?.let { { FieldNote(editor, Field.Description, null) } },
        maxLines = 4,
        isError = editor.problem(Field.Description) != null,
        readOnly = !editor.canEdit,
    )
    SkillSwitch(R.string.project_skills_editor_action, R.string.project_skills_editor_action_help,
        values.action, editor.canEdit) { editor.edit { copy(action = it) } }
    if (values.action) {
        OutlinedTextField(
            values.displayName,
            onValueChange = { editor.edit(Field.DisplayName) { copy(displayName = it) } },
            modifier = Modifier.fillMaxWidth(),
            label = { Text(stringResource(R.string.project_skills_editor_display_name)) },
            placeholder = {
                Text(values.name.trim().ifEmpty { stringResource(R.string.project_skills_editor_display_name_placeholder) })
            },
            supportingText = { FieldNote(editor, Field.DisplayName, stringResource(R.string.project_skills_editor_display_name_help)) },
            isError = editor.problem(Field.DisplayName) != null,
            readOnly = !editor.canEdit,
        )
    }
    SkillSwitch(R.string.project_skills_editor_invocable, R.string.project_skills_editor_invocable_help,
        values.modelInvocable, editor.canEdit) { editor.edit { copy(modelInvocable = it) } }
    val meter = stringResource(R.string.project_skills_editor_meter,
        formatKiB(editor.contentSizeBytes), formatKiB(SKILL_MAX_SIZE_BYTES)).takeUnless { editor.isReadOnly }
    OutlinedTextField(
        values.body,
        onValueChange = { editor.edit(Field.Body) { copy(body = it) } },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_body)) },
        placeholder = { Text(stringResource(R.string.project_skills_editor_body_placeholder)) },
        supportingText = { FieldNote(editor, Field.Body, meter) },
        textStyle = type.code,
        minLines = 6,
        maxLines = 16,
        isError = editor.problem(Field.Body) != null,
        readOnly = !editor.canEdit,
    )
}

@Composable
private fun SkillSwitch(title: Int, help: Int, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(title), style = CoderTheme.type.body)
            Text(stringResource(help), style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
        }
        Switch(checked, onCheckedChange = null, enabled = enabled, colors = coderSwitchColors())
    }
}

// Import from SKILL.md: paste the text or upload a file.
@Composable
private fun SkillImport(editor: ProjectSkillEditor) {
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    val resolver = LocalContext.current.applicationContext.contentResolver
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val data = try {
                withContext(Dispatchers.IO) { AttachmentFile(resolver, uri).readBounded(SKILL_MAX_SIZE_BYTES) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                return@launch editor.importFailed()
            }
            editor.importFile(data)
        }
    }
    OutlinedTextField(
        editor.importText,
        onValueChange = editor::editImport,
        readOnly = !editor.canEdit,
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_import)) },
        supportingText = { Text(stringResource(R.string.project_skills_editor_import_help), style = type.caption) },
        textStyle = type.code,
        minLines = 3,
        maxLines = 6,
    )
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(editor::importMarkdown, enabled = editor.canEdit && editor.importText.isNotBlank()) {
            Text(stringResource(R.string.project_skills_editor_import_action))
        }
        TextButton(enabled = editor.canEdit, onClick = {
            try {
                picker.launch(arrayOf("text/*", "application/octet-stream"))
            } catch (_: ActivityNotFoundException) {
                editor.importFailed()
            }
        }) { Text(stringResource(R.string.project_skills_editor_import_upload)) }
        if (editor.importText.isNotEmpty()) TextButton(onClick = { editor.editImport("") }, enabled = editor.canEdit) {
            Text(stringResource(R.string.project_skills_editor_import_clear))
        }
    }
    when (val status = editor.importStatus) {
        is ImportStatus.Parse -> ErrorLines(stringResource(R.string.project_skills_editor_import_parse_failed), status.message)
        ImportStatus.Empty -> ErrorLines(stringResource(R.string.project_skills_editor_import_empty),
            stringResource(R.string.project_skills_editor_import_empty_detail))
        ImportStatus.TooLarge -> ErrorLines(stringResource(R.string.project_skills_editor_import_too_large),
            stringResource(R.string.project_skills_editor_import_too_large_detail, formatKiB(SKILL_MAX_SIZE_BYTES)))
        ImportStatus.ReadFailed -> ErrorLines(stringResource(R.string.project_skills_editor_import_read_failed),
            stringResource(R.string.project_skills_editor_import_read_failed_detail))
        ImportStatus.Created -> Imported(R.string.project_skills_editor_import_done_create)
        ImportStatus.Edited -> Imported(R.string.project_skills_editor_import_done_edit)
        ImportStatus.EditedInvocable -> Imported(R.string.project_skills_editor_import_done_edit_invocable)
        null -> Unit
    }
}

@Composable
private fun Imported(detail: Int) = MessageLines(stringResource(R.string.project_skills_editor_import_done),
    stringResource(detail), CoderTheme.colors.contentSuccess)

@Composable
private fun ErrorLines(title: String, detail: String?) = MessageLines(title, detail, CoderTheme.colors.contentDestructive)

@Composable
private fun MessageLines(title: String, detail: String?, color: Color) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, style = CoderTheme.type.bodySmall, color = color)
        if (!detail.isNullOrBlank()) Text(detail, style = CoderTheme.type.caption, color = CoderTheme.colors.contentSecondary)
    }
}

// A field's error once it was touched, else its hint.
@Composable
private fun FieldNote(editor: ProjectSkillEditor, field: Field, hint: String?) {
    val error = editor.problem(field)?.let { problem ->
        when (problem) {
            Problem.Required -> stringResource(R.string.project_skills_validation_name_required)
            Problem.Pattern -> stringResource(R.string.project_skills_validation_name_pattern)
            Problem.Taken -> stringResource(R.string.project_skills_validation_name_taken)
            Problem.DescriptionTooLarge -> stringResource(R.string.project_skills_validation_description)
            Problem.BodyRequired -> stringResource(R.string.project_skills_validation_body)
            Problem.ContentTooLarge -> stringResource(R.string.project_skills_validation_content, formatKiB(SKILL_MAX_SIZE_BYTES))
            Problem.DisplayNameTooLong -> stringResource(R.string.project_skills_validation_display_name)
        }
    }
    (error ?: hint)?.let { Text(it, style = CoderTheme.type.caption) }
}

// skillError (SkillsTable.tsx): the server's message, else a text for the
// status, else the action's fallback.
@Composable
private fun ErrorText(error: Exception, fallback: Int) {
    val http = error as? HttpFailure
    val message = http?.apiMessage?.ifBlank { null } ?: (error as? SkillMarkdownException)?.message ?: stringResource(when (http?.status) {
        400 -> R.string.project_skills_error_invalid
        403 -> R.string.project_skills_error_forbidden
        404 -> R.string.project_skills_error_not_found
        409 -> R.string.project_skills_error_conflict
        else -> fallback
    })
    ErrorLines(message, http?.detail)
}

@Composable
private fun BoxScope.NoticeSnackbar(notice: ProjectSkillsModel.Notice, onDone: () -> Unit) {
    val message = notice.message ?: stringResource(when (notice.kind) {
        Kind.Created -> R.string.project_skills_toast_created
        Kind.Saved -> R.string.project_skills_toast_saved
        Kind.Deleted -> R.string.project_skills_toast_deleted
        Kind.DeletedWhileEditing -> R.string.project_skills_toast_deleted_editing
        Kind.UpdateFailed -> R.string.project_skills_toast_update_failed
        Kind.DownloadFailed -> R.string.project_skills_error_download
    }, notice.name.orEmpty())
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(notice) {
        snackbar.showSnackbar(message)
        onDone()
    }
    SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding())
}

// The Skills row's summary (iOS ProjectPageView): "None", or the count and how
// many are disabled. Null while the list loads.
@Composable
private fun projectSkillsSummary(model: ProjectSkillsModel): String? {
    val skills = model.skills ?: return if (model.failed) stringResource(R.string.project_skills_unknown) else null
    if (skills.isEmpty()) return stringResource(R.string.project_skills_summary_none)
    val count = pluralStringResource(R.plurals.project_skills_summary, skills.size, skills.size)
    val disabled = skills.count { !it.enabled }
    return if (disabled > 0) stringResource(R.string.project_skills_summary_disabled, count, disabled) else count
}

// The project page's setup row: opens the skills screen.
@Composable
internal fun SkillsSetupCard(model: ProjectSkillsModel, onOpen: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Column(Modifier.fillMaxWidth()) {
        Text(stringResource(R.string.project_skills_setup_title).uppercase(),
            style = type.mono, color = colors.contentSecondary,
            modifier = Modifier.padding(start = 12.dp, top = 18.dp, bottom = 8.dp).semantics { heading() })
        SettingsGroup {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onOpen),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_sparkle), null, Modifier.size(20.dp), tint = colors.contentSecondary)
                Text(stringResource(R.string.project_skills_title), Modifier.weight(1f),
                    style = type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                projectSkillsSummary(model)?.let {
                    Text(it, style = type.bodySmall, color = colors.contentSecondary)
                }
                Icon(painterResource(R.drawable.ic_conversation_chevron), null, Modifier.size(20.dp),
                    tint = colors.contentSecondary)
            }
        }
    }
}
