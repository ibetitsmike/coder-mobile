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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.coder.agents.R
import com.coder.agents.auth.HttpFailure
import com.coder.agents.conversation.readBounded
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ProjectSkill
import com.coder.agents.chats.ProjectSkillEdit
import com.coder.agents.chats.SKILL_MAX_DISPLAY_NAME_CHARS
import com.coder.agents.chats.SKILL_MAX_SIZE_BYTES
import com.coder.agents.chats.SKILLS_MAX_PER_OWNER
import com.coder.agents.chats.SkillMarkdownException
import com.coder.agents.chats.buildSkillMarkdown
import com.coder.agents.chats.formatKiB
import com.coder.agents.chats.isValidSkillDescription
import com.coder.agents.chats.isValidSkillName
import com.coder.agents.chats.parseSkillMarkdown
import com.coder.agents.chats.skillContentBytes
import com.coder.agents.ui.theme.CoderTheme
import java.time.Instant
import java.util.Locale
import androidx.compose.ui.draw.clip
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The project's skills (docs/06 section 7.7): one model per project, a
// pushed screen with the list, and the structured editor sheet. iOS mirrors
// SkillsListModel, SkillEditorModel and their views; the web is
// ProjectSkillsDialog.tsx and SkillEditor.tsx.
internal class ProjectSkillsModel(
    val source: ChatSource,
    val project: ChatProject,
    private val onExpired: () -> Unit,
    // Invalidates the composer's skill directory after any change.
    private val onChanged: () -> Unit = {},
) {
    enum class Kind { Created, Saved, Deleted, DeletedWhileEditing, UpdateFailed, DownloadFailed }

    class Notice(val kind: Kind, val name: String? = null)

    // Null while nothing loaded yet; a failed refresh keeps the last list.
    var skills by mutableStateOf<List<ProjectSkill>?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var notice by mutableStateOf<Notice?>(null)
        internal set
    // The delete confirmation's error, shown inside its dialog.
    var deleteError by mutableStateOf<Exception?>(null)
        internal set
    var downloadingName by mutableStateOf<String?>(null)
        private set

    val canEdit get() = project.update
    val atLimit get() = (skills?.size ?: 0) >= SKILLS_MAX_PER_OWNER
    val existingNames: Set<String> get() = skills.orEmpty().map { it.name.lowercase(Locale.US) }.toSet()

    private val pending = mutableStateMapOf<String, Boolean>()

    fun isEnabled(skill: ProjectSkill) = pending[skill.name] ?: skill.enabled
    fun isPending(skill: ProjectSkill) = skill.name in pending

    fun clearNotice() { notice = null }

    suspend fun load() {
        failed = false
        try {
            skills = source.projectSkills(project)
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (_: Exception) {
            // Nothing loaded yet: the screen shows the error with a retry.
            if (skills == null) failed = true
        }
    }

    // PATCH {enabled}; the switch shows the new value while the write runs.
    suspend fun setEnabled(skill: ProjectSkill, enabled: Boolean) {
        if (skill.name in pending) return
        pending[skill.name] = enabled
        try {
            source.saveProjectSkill(project, skill.name, ProjectSkillEdit(enabled = enabled))
            onChanged()
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (_: Exception) {
            notice = Notice(Kind.UpdateFailed, skill.name)
        } finally {
            pending.remove(skill.name)
            load()
        }
    }

    // Deletes and closes the confirmation on success; a 404 also counts,
    // as the web removes the detail then.
    suspend fun remove(skill: ProjectSkill): Boolean {
        deleteError = null
        return try {
            source.deleteProjectSkill(project, skill.name)
            onChanged()
            notice = Notice(Kind.Deleted)
            skills = skills.orEmpty().filter { it.name != skill.name }
            load()
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
            false
        } catch (e: Exception) {
            if ((e as? HttpFailure)?.status == 404) {
                notice = Notice(Kind.DeletedWhileEditing)
                skills = skills.orEmpty().filter { it.name != skill.name }
                load()
                true
            } else {
                deleteError = e
                false
            }
        }
    }

    // downloadSkillFile: the stored SKILL.md as {name}.md.
    suspend fun download(skill: ProjectSkill, save: (String, ByteArray) -> Unit) {
        if (downloadingName != null) return
        downloadingName = skill.name
        try {
            val detail = source.projectSkill(project, skill.name)
            save("${skill.name}.md", detail.content.toByteArray())
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (_: Exception) {
            notice = Notice(Kind.DownloadFailed)
        } finally {
            downloadingName = null
        }
    }

    // A toast after the editor saved; the editor closes when this returns.
    internal suspend fun saved(created: Boolean) {
        onChanged()
        notice = Notice(if (created) Kind.Created else Kind.Saved)
        load()
    }

    internal suspend fun editedSkillWasDeleted() {
        notice = Notice(Kind.DeletedWhileEditing)
        load()
    }

    fun makeEditor(name: String?) = ProjectSkillEditor(source, project, this, name, onExpired)
}

// The editor's fields, validation, SKILL.md import and save. The caller
// keeps it in rememberSaveable so a draft survives rotation and a process
// restore until it saves or is dropped.
internal class ProjectSkillEditor(
    private val source: ChatSource,
    private val project: ChatProject,
    private val list: ProjectSkillsModel,
    // Null: create. Otherwise the name of the skill being edited or viewed.
    val editing: String?,
    private val onExpired: () -> Unit,
) {
    enum class Field { Name, Description, Body, DisplayName }

    sealed class Problem {
        data object Required : Problem()
        data object Pattern : Problem()
        data object Taken : Problem()
        data object DescriptionTooLarge : Problem()
        data object BodyRequired : Problem()
        data object ContentTooLarge : Problem()
        data object DisplayNameTooLong : Problem()
    }

    sealed class ImportStatus {
        // "Could not parse SKILL.md" with the parser's message.
        data class Parse(val message: String) : ImportStatus()
        data object Empty : ImportStatus()
        data object TooLarge : ImportStatus()
        data object ReadFailed : ImportStatus()
        enum class DoneDetail { Create, Edit, EditInvocable }
        data class Done(val detail: DoneDetail) : ImportStatus()
    }

    val isCreate = editing == null

    var name by mutableStateOf("")
    var description by mutableStateOf("")
    var body by mutableStateOf("")
    var displayName by mutableStateOf("")
    var action by mutableStateOf(false)
    var modelInvocable by mutableStateOf(true)
    var importText by mutableStateOf("")
    var importStatus by mutableStateOf<ImportStatus?>(null)
        internal set

    private var touched by mutableStateOf(emptySet<Field>())
    // True once the saver restored a draft: the detail load then fills only
    // the fields the draft left blank, instead of wiping the draft.
    private var restored = false
    var loading by mutableStateOf(false)
        private set
    var loadError by mutableStateOf<Exception?>(null)
        private set
    var saving by mutableStateOf(false)
        private set
    var submitError by mutableStateOf<Exception?>(null)
        private set

    // The values the editor opened with; null until an existing skill loads.
    // In memory only: after a restore the detail loads again and the draft
    // keeps whatever the saver kept.
    private var opened by mutableStateOf<Values?>(null)
    // The sheet shows a spinner until an existing skill's detail has loaded.
    val hasOpened get() = opened != null

    init {
        // A create editor compares against the empty form; an edit editor's
        // baseline loads with the skill's stored values.
        if (isCreate) opened = Values("", "", "", false, "", true)
    }

    private data class Values(
        val name: String, val description: String, val body: String,
        val action: Boolean, val displayName: String, val modelInvocable: Boolean,
    )

    val isReadOnly = !list.canEdit

    fun touch(field: Field) { touched = touched + field }

    // Fills the fields from a full SKILL.md. On edit the name stays, and
    // automatic use changes only when the file sets it.
    fun importMarkdown() {
        val content = importText
        if (content.isBlank()) return
        val parsed = try {
            parseSkillMarkdown(content)
        } catch (e: SkillMarkdownException) {
            importStatus = ImportStatus.Parse(e.message ?: "")
            return
        }
        if (isCreate) {
            // A file without the setting must not keep an earlier import's.
            modelInvocable = true
            name = parsed.name
            description = parsed.description
            body = parsed.body
            if (parsed.modelInvocable != null) modelInvocable = parsed.modelInvocable
            touched += setOf(Field.Name, Field.Description, Field.Body)
        } else {
            description = parsed.description
            body = parsed.body
            if (parsed.modelInvocable != null) modelInvocable = parsed.modelInvocable
            touched += setOf(Field.Description, Field.Body)
        }
        importText = ""
        importStatus = null
        val detail = when {
            isCreate -> ImportStatus.DoneDetail.Create
            parsed.modelInvocable == null -> ImportStatus.DoneDetail.Edit
            else -> ImportStatus.DoneDetail.EditInvocable
        }
        importStatus = ImportStatus.Done(detail)
    }

    // "Upload file": the size check, then the same import as a paste.
    fun importFile(data: ByteArray?) {
        importStatus = null
        if (data == null) {
            importStatus = ImportStatus.ReadFailed
            return
        }
        if (data.size > SKILL_MAX_SIZE_BYTES) {
            importStatus = ImportStatus.TooLarge
            return
        }
        val content = String(data, Charsets.UTF_8)
        if (content.isBlank()) {
            importStatus = ImportStatus.Empty
            return
        }
        importText = content
        importStatus = null
        importMarkdown()
    }

    // The web's validation, whether or not a field was touched.
    val errors: Map<Field, Problem>
        get() {
            val errors = mutableMapOf<Field, Problem>()
            val name = name.trim()
            when {
                name.isEmpty() -> errors[Field.Name] = Problem.Required
                !isValidSkillName(name) -> errors[Field.Name] = Problem.Pattern
                isCreate && name.lowercase(Locale.US) in list.existingNames ->
                    errors[Field.Name] = Problem.Taken
            }
            if (!isValidSkillDescription(description)) errors[Field.Description] = Problem.DescriptionTooLarge
            if (body.trim().isEmpty()) errors[Field.Body] = Problem.BodyRequired
            else if (skillContentBytes(buildSkillMarkdown(name, description, body)) > SKILL_MAX_SIZE_BYTES)
                errors[Field.Body] = Problem.ContentTooLarge
            if (action && displayName.trim().codePointCount(0, displayName.trim().length) > SKILL_MAX_DISPLAY_NAME_CHARS)
                errors[Field.DisplayName] = Problem.DisplayNameTooLong
            return errors
        }

    // A touched field's error, shown beside it.
    fun problem(field: Field): Problem? = if (field in touched) errors[field] else null

    val contentSizeBytes: Int
        get() = skillContentBytes(buildSkillMarkdown(name.trim(), description, body.trim()))

    val dirty: Boolean
        get() {
            val opened = opened ?: return false
            return Values(name, description, body, action, displayName, modelInvocable) != opened
        }

    val canSave: Boolean
        get() = !isReadOnly && !saving && opened != null && errors.isEmpty() && dirty

    suspend fun load() {
        val stored = editing ?: return
        if (opened != null || loading) return
        loading = true
        loadError = null
        try {
            val detail = source.projectSkill(project, stored)
            val parsed = parseSkillMarkdown(detail.content)
            opened = Values(detail.skill.name, detail.skill.description, parsed.body,
                detail.skill.action, detail.skill.displayName, detail.skill.modelInvocable)
            if (restored) {
                if (name.isEmpty()) name = detail.skill.name
                if (description.isEmpty()) description = detail.skill.description
                if (body.isEmpty()) body = parsed.body
                if (displayName.isEmpty()) displayName = detail.skill.displayName
            } else {
                name = detail.skill.name
                description = detail.skill.description
                body = parsed.body
                action = detail.skill.action
                displayName = detail.skill.displayName
                modelInvocable = detail.skill.modelInvocable
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
        } catch (e: Exception) {
            loadError = e
        } finally {
            loading = false
        }
    }

    // Saves and returns true when the editor should close.
    suspend fun submit(): Boolean {
        touched += setOf(Field.Name, Field.Description, Field.Body, Field.DisplayName)
        if (!canSave) return false
        val opened = requireNotNull(opened)
        val values = Values(name.trim(), description.trim(), body.trim(), action,
            displayName.trim(), modelInvocable)
        saving = true
        submitError = null
        try {
            val content = buildSkillMarkdown(values.name, values.description, values.body)
            val edit = if (isCreate) {
                ProjectSkillEdit(
                    content = content, action = values.action, modelInvocable = values.modelInvocable,
                    displayName = if (values.action) values.displayName else null,
                )
            } else {
                // A settings-only edit keeps the stored SKILL.md as written.
                val contentChanged = values.name != opened.name ||
                    values.description != opened.description.trim() ||
                    values.body != opened.body
                ProjectSkillEdit(
                    content = if (contentChanged) content else null, action = values.action,
                    modelInvocable = values.modelInvocable,
                    displayName = if (values.action) values.displayName else null,
                )
            }
            source.saveProjectSkill(project, editing, edit)
            list.saved(isCreate)
            return true
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            onExpired()
            return false
        } catch (e: Exception) {
            if (!isCreate && (e as? HttpFailure)?.status == 404) {
                list.editedSkillWasDeleted()
                return true
            }
            submitError = e
            return false
        } finally {
            saving = false
        }
    }

    // The draft the saver keeps; the screen rebuilds the editor from it.
    // Testable with the saver's saved state (ProjectForm.restore).
    internal fun restore(name: String, description: String, body: String, displayName: String,
        action: Boolean, modelInvocable: Boolean, touched: Set<Field>, importText: String) {
        restored = true
        this.name = name
        this.description = description
        this.body = body
        this.displayName = displayName
        this.action = action
        this.modelInvocable = modelInvocable
        this.touched = touched
        this.importText = importText
        importStatus = null
    }

    val savedState: List<Any?>
        get() = listOf(name, description, body, displayName, action, modelInvocable,
            touched.map { it.name }, importText)

    companion object {
        // The screen passes its source, project and list, so a restored
        // editor keeps editing the same skill (ProjectForm's saver).
        @Suppress("UNCHECKED_CAST")
        fun saver(
            source: ChatSource,
            project: ChatProject,
            list: ProjectSkillsModel,
            editing: String?,
            onExpired: () -> Unit,
        ): Saver<ProjectSkillEditor, List<Any?>> = Saver(
            save = { it.savedState },
            restore = { saved ->
                ProjectSkillEditor(source, project, list, editing, onExpired).apply {
                    restore(
                        saved[0] as String, saved[1] as String, saved[2] as String, saved[3] as String,
                        saved[4] as Boolean, saved[5] as Boolean,
                        (saved[6] as List<String>).map { Field.valueOf(it) }.toSet(), saved[7] as String,
                    )
                }
            },
        )
    }
}

// The pushed screen (SkillsListScreen): the description, the list, a New
// button for editors, and the editor sheet. The model comes from the
// project page, which also shows the summary row.
@Composable
internal fun ProjectSkillsScreen(
    model: ProjectSkillsModel,
    onExpired: () -> Unit,
    onBack: () -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    var now by remember { mutableStateOf(Instant.now()) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(lifecycle) {
        lifecycle.repeatOnStart(onExpired) {
            while (true) {
                delay(30_000)
                now = Instant.now()
            }
        }
    }
    // Editing (or creating) is remembered: null closed, "" create, else the
    // skill's name. View mode is read-only for viewers.
    var editorName by rememberSaveable { mutableStateOf<String?>(null) }
    // Keyed by the name so reopening resets, and a restored draft keeps
    // editing the same skill after a process restore.
    var editor by rememberSaveable(editorName, stateSaver = ProjectSkillEditor.saver(
        model.source, model.project, model, editorName, onExpired,
    )) { mutableStateOf(model.makeEditor(editorName)) }
    LaunchedEffect(editor) { editor.load() }
    var removing by rememberSaveable { mutableStateOf<String?>(null) }

    BackHandler(onBack = onBack)
    Box(Modifier.fillMaxSize()) {
        SettingsPage(R.string.project_skills_title, onBack) {
            Text(stringResource(R.string.project_skills_description), style = type.bodySmall, color = colors.contentSecondary)
            if (model.canEdit) {
                OutlinedButton(enabled = !model.atLimit, onClick = { editorName = "" }) {
                    Icon(painterResource(R.drawable.ic_plus), null, Modifier.size(18.dp))
                    Text(stringResource(R.string.project_skills_new), Modifier.padding(start = 8.dp))
                }
            }
            when {
                model.failed -> SettingsLoadError { scope.launch { model.load() } }
                else -> SkillsList(model, now, scope, onOpen = { editorName = it }, onRemove = { removing = it.name })
            }
            if (model.atLimit && model.canEdit) {
                Text(stringResource(R.string.project_skills_limit), style = type.bodySmall, color = colors.contentWarning)
            }
        }
        // The toasts.
        model.notice?.let { notice ->
            val message = when (notice.kind) {
                ProjectSkillsModel.Kind.Created -> stringResource(R.string.project_skills_toast_created)
                ProjectSkillsModel.Kind.Saved -> stringResource(R.string.project_skills_toast_saved)
                ProjectSkillsModel.Kind.Deleted -> stringResource(R.string.project_skills_toast_deleted)
                ProjectSkillsModel.Kind.DeletedWhileEditing -> stringResource(R.string.project_skills_toast_deleted_editing)
                ProjectSkillsModel.Kind.UpdateFailed -> stringResource(R.string.project_skills_toast_update_failed, notice.name ?: "")
                ProjectSkillsModel.Kind.DownloadFailed -> stringResource(R.string.project_skills_error_download)
            }
            NoticeSnackbar(message) { model.clearNotice() }
        }
    }
    // The editor sheet.
    if (editorName != null) {
        SkillEditorSheet(editor) { editorName = null }
    }
    // The delete confirmation.
    val removedName = removing
    if (removedName != null) {
        val skill = model.skills.orEmpty().firstOrNull { it.name == removedName }
        if (skill == null) {
            removing = null
        } else {
            DeleteConfirmDialog(model, skill) { removing = null }
        }
    }
}

@Composable
private fun DeleteConfirmDialog(model: ProjectSkillsModel, skill: ProjectSkill, close: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    AlertDialog(
        onDismissRequest = close,
        title = { Text(stringResource(R.string.skills_delete), style = type.heading) },
        text = { Text(stringResource(R.string.skills_confirm_delete, skill.name), style = type.body) },
        confirmButton = {
            TextButton(enabled = !model.isPending(skill), onClick = {
                scope.launch {
                    if (model.remove(skill)) close()
                }
            }) {
                Text(stringResource(R.string.skills_delete), color = colors.contentDestructive)
            }
        },
        dismissButton = { TextButton(enabled = !model.isPending(skill), onClick = close) { Text(stringResource(android.R.string.cancel)) } },
    )
    model.deleteError?.let { error ->
        val (message, detail) = skillError(error, R.string.project_skills_error_delete)
        AlertDialog(
            onDismissRequest = { model.deleteError = null },
            title = { Text(message, style = type.heading) },
            text = { detail?.let { Text(it, style = type.body) } ?: Unit },
            confirmButton = { TextButton(onClick = { model.deleteError = null }) { Text(stringResource(android.R.string.ok)) } },
        )
    }
}

// The skill list inside a grouped card. Loading keeps the spinner; the empty
// states and rows follow the iOS SkillsListModel's lists.
@Composable
private fun SkillsList(
    model: ProjectSkillsModel,
    now: Instant,
    scope: CoroutineScope,
    onOpen: (String) -> Unit,
    onRemove: (ProjectSkill) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val skills = model.skills
    if (skills == null) {
        Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) { CoderSpinner() }
        return
    }
    if (skills.isEmpty()) {
        if (model.canEdit) {
            Text(stringResource(R.string.project_skills_empty_editor), style = type.bodySmall, color = colors.contentSecondary)
            OutlinedButton(onClick = { onOpen("") }) {
                Text(stringResource(R.string.project_skills_empty_editor_button))
            }
        } else {
            Text(stringResource(R.string.project_skills_empty_readonly), style = type.bodySmall, color = colors.contentSecondary)
        }
        return
    }
    SettingsGroup {
        skills.forEachIndexed { index, skill ->
            if (index > 0) HorizontalDivider(color = colors.borderDefault)
            SkillRow(model, skill, now, scope, onOpen, onRemove)
        }
    }
}

@Composable
private fun SkillRow(
    model: ProjectSkillsModel,
    skill: ProjectSkill,
    now: Instant,
    scope: CoroutineScope,
    onOpen: (String) -> Unit,
    onRemove: (ProjectSkill) -> Unit,
) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val download = LocalAttachmentDownload.current
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(
            Modifier.weight(1f).heightIn(min = 48.dp).clickable(role = Role.Button) { onOpen(skill.name) },
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(skill.name, Modifier.weight(1f, fill = false), style = type.listTitle,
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
            IconButton(onClick = { menu = true }, enabled = model.downloadingName == null) {
                Icon(painterResource(R.drawable.ic_more), stringResource(R.string.action_more))
            }
            AgentMenu(menu, { menu = false }) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.skills_download)) },
                    enabled = download != null && model.downloadingName == null,
                    onClick = {
                        menu = false
                        download?.let { save -> scope.launch { model.download(skill, save) } }
                    })
                DropdownMenuItem(
                    text = { Text(stringResource(
                        if (model.canEdit) R.string.project_skills_menu_edit else R.string.project_skills_menu_view)) },
                    onClick = {
                        menu = false
                        onOpen(skill.name)
                    })
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.project_skills_menu_delete), color = colors.contentDestructive) },
                    onClick = {
                        menu = false
                        onRemove(skill)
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
private fun SkillEditorSheet(editor: ProjectSkillEditor, onClose: () -> Unit) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    val scope = rememberCoroutineScope()
    var confirmDiscard by remember { mutableStateOf(false) }
    fun requestClose() {
        if (editor.dirty && !editor.isReadOnly && !editor.saving) confirmDiscard = true else onClose()
    }
    AgentSheet(onDismissRequest = { requestClose() }) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TextButton(onClick = { requestClose() }, enabled = !editor.saving) {
                Text(stringResource(
                    if (editor.isReadOnly) R.string.project_skills_editor_close else R.string.project_skills_editor_cancel))
            }
            Spacer(Modifier.weight(1f))
            Button(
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
            if (!editor.isCreate && !editor.hasOpened) {
                // The detail is still loading, or failed to.
                val loadError = editor.loadError
                when {
                    editor.loading -> Box(Modifier.fillMaxWidth().padding(vertical = 24.dp),
                        contentAlignment = Alignment.Center) { CoderSpinner() }
                    loadError != null -> {
                        ErrorText(loadError, R.string.project_skills_load_failed)
                        TextButton(onClick = { scope.launch { editor.load() } }) {
                            Text(stringResource(R.string.chat_retry))
                        }
                    }
                }
            } else {
                SkillEditorFields(editor)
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
                null
            }
            editor.importFile(data)
        }
    }
    // Import from SKILL.md: paste, clear, or upload a file.
    OutlinedTextField(
        editor.importText,
        onValueChange = { editor.importText = it; editor.importStatus = null },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_import)) },
        supportingText = { Text(stringResource(R.string.project_skills_editor_import_help), style = type.caption) },
        textStyle = type.code,
        minLines = 3,
        maxLines = 6,
    )
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedButton(enabled = editor.importText.isNotBlank(), onClick = { editor.importMarkdown() }) {
            Text(stringResource(R.string.project_skills_editor_import_action))
        }
        TextButton(enabled = editor.importText.isNotBlank(), onClick = { editor.importText = ""; editor.importStatus = null }) {
            Text(stringResource(R.string.project_skills_editor_import_clear))
        }
        TextButton(onClick = {
            try {
                picker.launch(arrayOf("text/*", "application/octet-stream"))
            } catch (_: ActivityNotFoundException) {
                editor.importFile(null)
            }
        }) {
            Text(stringResource(R.string.project_skills_editor_import_upload))
        }
    }
    ImportStatusText(editor.importStatus)
    // Name.
    OutlinedTextField(
        editor.name,
        onValueChange = { editor.name = it; editor.touch(ProjectSkillEditor.Field.Name) },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_name)) },
        placeholder = { Text(stringResource(R.string.project_skills_editor_name_placeholder)) },
        supportingText = { Text(stringResource(R.string.project_skills_editor_name_hint), style = type.caption) },
        isError = editor.problem(ProjectSkillEditor.Field.Name) != null,
        readOnly = editor.isReadOnly,
    )
    FieldProblem(editor, ProjectSkillEditor.Field.Name)
    // Description.
    OutlinedTextField(
        editor.description,
        onValueChange = { editor.description = it; editor.touch(ProjectSkillEditor.Field.Description) },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_description_label)) },
        placeholder = { Text(stringResource(R.string.project_skills_editor_description_placeholder)) },
        isError = editor.problem(ProjectSkillEditor.Field.Description) != null,
        readOnly = editor.isReadOnly,
    )
    FieldProblem(editor, ProjectSkillEditor.Field.Description)
    // Show as action, with the display name while it is on.
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.project_skills_editor_action), style = type.body)
            Text(stringResource(R.string.project_skills_editor_action_help), style = type.caption, color = colors.contentSecondary)
        }
        Switch(editor.action, onCheckedChange = { editor.action = it }, enabled = !editor.isReadOnly)
    }
    if (editor.action) {
        OutlinedTextField(
            editor.displayName,
            onValueChange = { editor.displayName = it; editor.touch(ProjectSkillEditor.Field.DisplayName) },
            modifier = Modifier.fillMaxWidth(),
            label = { Text(stringResource(R.string.project_skills_editor_display_name)) },
            placeholder = { Text(stringResource(R.string.project_skills_editor_display_name_placeholder)) },
            supportingText = { Text(stringResource(R.string.project_skills_editor_display_name_help), style = type.caption) },
            isError = editor.problem(ProjectSkillEditor.Field.DisplayName) != null,
            readOnly = editor.isReadOnly,
        )
        FieldProblem(editor, ProjectSkillEditor.Field.DisplayName)
    }
    // Agents can use it automatically.
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.project_skills_editor_invocable), style = type.body)
            Text(stringResource(R.string.project_skills_editor_invocable_help), style = type.caption, color = colors.contentSecondary)
        }
        Switch(editor.modelInvocable, onCheckedChange = { editor.modelInvocable = it }, enabled = !editor.isReadOnly)
    }
    // Body.
    OutlinedTextField(
        editor.body,
        onValueChange = { editor.body = it; editor.touch(ProjectSkillEditor.Field.Body) },
        modifier = Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.project_skills_editor_body)) },
        placeholder = { Text(stringResource(R.string.project_skills_editor_body_placeholder)) },
        textStyle = type.code,
        minLines = 6,
        maxLines = 16,
        isError = editor.problem(ProjectSkillEditor.Field.Body) != null,
        readOnly = editor.isReadOnly,
    )
    FieldProblem(editor, ProjectSkillEditor.Field.Body)
    Text(
        stringResource(R.string.project_skills_editor_meter, formatKiB(editor.contentSizeBytes), formatKiB(SKILL_MAX_SIZE_BYTES)),
        style = type.caption, color = colors.contentSecondary,
    )
}

@Composable
private fun ImportStatusText(status: ProjectSkillEditor.ImportStatus?) {
    val type = CoderTheme.type
    val destructive = CoderTheme.colors.contentDestructive
    when (status) {
        is ProjectSkillEditor.ImportStatus.Parse ->
            StatusLines(listOf(stringResource(R.string.project_skills_editor_import_parse_failed), status.message), destructive)
        is ProjectSkillEditor.ImportStatus.Empty ->
            StatusLines(listOf(stringResource(R.string.project_skills_editor_import_empty),
                stringResource(R.string.project_skills_editor_import_empty_detail)), destructive)
        is ProjectSkillEditor.ImportStatus.TooLarge ->
            StatusLines(listOf(stringResource(R.string.project_skills_editor_import_too_large),
                stringResource(R.string.project_skills_editor_import_too_large_detail, formatKiB(SKILL_MAX_SIZE_BYTES))), destructive)
        is ProjectSkillEditor.ImportStatus.ReadFailed ->
            StatusLines(listOf(stringResource(R.string.project_skills_editor_import_read_failed),
                stringResource(R.string.project_skills_editor_import_read_failed_detail)), destructive)
        is ProjectSkillEditor.ImportStatus.Done -> when (status.detail) {
            ProjectSkillEditor.ImportStatus.DoneDetail.Create ->
                StatusLines(listOf(stringResource(R.string.project_skills_editor_import_done),
                    stringResource(R.string.project_skills_editor_import_done_create)), CoderTheme.colors.contentSecondary)
            ProjectSkillEditor.ImportStatus.DoneDetail.Edit ->
                StatusLines(listOf(stringResource(R.string.project_skills_editor_import_done),
                    stringResource(R.string.project_skills_editor_import_done_edit)), CoderTheme.colors.contentSecondary)
            ProjectSkillEditor.ImportStatus.DoneDetail.EditInvocable ->
                StatusLines(listOf(stringResource(R.string.project_skills_editor_import_done),
                    stringResource(R.string.project_skills_editor_import_done_edit_invocable)), CoderTheme.colors.contentSecondary)
        }
        null -> Unit
    }
}

@Composable
private fun StatusLines(lines: List<String>, color: Color) {
    val type = CoderTheme.type
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        lines.forEachIndexed { index, line ->
            Text(line, style = if (index == 0) type.bodySmall else type.caption, color = color)
        }
    }
}

@Composable
private fun FieldProblem(editor: ProjectSkillEditor, field: ProjectSkillEditor.Field) {
    val problem = editor.problem(field) ?: return
    val message = stringResource(when (problem) {
        ProjectSkillEditor.Problem.Required -> R.string.project_skills_validation_name_required
        ProjectSkillEditor.Problem.Pattern -> R.string.project_skills_validation_name_pattern
        ProjectSkillEditor.Problem.Taken -> R.string.project_skills_validation_name_taken
        ProjectSkillEditor.Problem.DescriptionTooLarge -> R.string.project_skills_validation_description
        ProjectSkillEditor.Problem.BodyRequired -> R.string.project_skills_validation_body
        ProjectSkillEditor.Problem.ContentTooLarge -> R.string.project_skills_validation_content
        ProjectSkillEditor.Problem.DisplayNameTooLong -> R.string.project_skills_validation_display_name
    }, formatKiB(SKILL_MAX_SIZE_BYTES))
    Text(message, style = CoderTheme.type.caption, color = CoderTheme.colors.contentDestructive)
}

@Composable
private fun ErrorText(error: Exception, fallback: Int) {
    val (message, detail) = skillError(error, fallback)
    val type = CoderTheme.type
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(message, style = type.bodySmall, color = CoderTheme.colors.contentDestructive)
        detail?.let { Text(it, style = type.caption, color = CoderTheme.colors.contentDestructive) }
    }
}

// skillError: the server's message first, then the status mapping of the
// web's ProjectSkillsDialog, else the action's fallback.
@Composable
internal fun skillError(error: Exception, fallback: Int): Pair<String, String?> = when (error) {
    is HttpFailure -> when {
        !error.apiMessage.isNullOrBlank() -> error.apiMessage to error.detail
        error.status == 400 -> stringResource(R.string.project_skills_error_invalid) to error.detail
        error.status == 403 -> stringResource(R.string.project_skills_error_forbidden) to error.detail
        error.status == 404 -> stringResource(R.string.project_skills_error_not_found) to error.detail
        error.status == 409 -> stringResource(R.string.project_skills_error_conflict) to error.detail
        else -> stringResource(fallback) to error.detail
    }
    else -> stringResource(fallback) to null
}

// One toast per notice, at the screen's bottom edge.
@Composable
private fun BoxScope.NoticeSnackbar(message: String, onDone: () -> Unit) {
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(message) {
        snackbar.showSnackbar(message, duration = SnackbarDuration.Short)
        onDone()
    }
    SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).safeDrawingPadding())
}

// The setup row's summary (iOS ProjectPageView): "None", "1 skill" or the
// count plus ", k disabled". Null while the list loads, "Unknown" when the
// last load failed.
@Composable
internal fun projectSkillsSummary(model: ProjectSkillsModel): String? {
    val skills = model.skills ?: return if (model.failed) stringResource(R.string.project_skills_unknown) else null
    val base = pluralStringResource(R.plurals.project_skills_summary, skills.size, skills.size)
    val disabled = skills.count { !it.enabled }
    return if (disabled > 0) stringResource(R.string.project_skills_summary_disabled, base, disabled) else base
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
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button, onClick = onOpen)
                .padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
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
