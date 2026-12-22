package com.coder.agents.ui

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.SessionExpired
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSource
import com.coder.agents.chats.ProjectSkill
import com.coder.agents.chats.ProjectSkillEdit
import com.coder.agents.chats.SKILLS_MAX_PER_OWNER
import com.coder.agents.chats.SKILL_MAX_DISPLAY_NAME_CHARS
import com.coder.agents.chats.SKILL_MAX_SIZE_BYTES
import com.coder.agents.chats.SkillMarkdownException
import com.coder.agents.chats.buildSkillMarkdown
import com.coder.agents.chats.isValidSkillDescription
import com.coder.agents.chats.isValidSkillName
import com.coder.agents.chats.parseSkillMarkdown
import com.coder.agents.chats.skillContentBytes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext

// The project's skills (docs/06 section 7.7), as iOS's SkillsListModel and
// the web's ProjectSkillsDialog.tsx.
internal class ProjectSkillsModel(
    val source: ChatSource,
    val project: ChatProject,
    val onExpired: () -> Unit,
    // Invalidates the composer's skill directory after any change.
    private val onChanged: suspend () -> Unit = {},
) {
    enum class Kind { Created, Saved, Deleted, DeletedWhileEditing, UpdateFailed, DownloadFailed }

    // The server's message wins over the kind's own text.
    class Notice(val kind: Kind, val name: String? = null, val message: String? = null)

    // Null while nothing loaded yet; a failed refresh keeps the last list.
    var skills by mutableStateOf<List<ProjectSkill>?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var notice by mutableStateOf<Notice?>(null)
        private set
    // The delete confirmation's progress and error.
    var deleting by mutableStateOf(false)
        private set
    var deleteError by mutableStateOf<Exception?>(null)
        private set
    var downloading by mutableStateOf(false)
        private set

    val canEdit get() = project.update
    val atLimit get() = skills.orEmpty().size >= SKILLS_MAX_PER_OWNER
    val canCreate get() = canEdit && skills != null && !atLimit

    private val pending = mutableStateMapOf<String, Boolean>()
    private var loads = 0

    fun isEnabled(skill: ProjectSkill) = pending[skill.name] ?: skill.enabled
    fun isPending(skill: ProjectSkill) = skill.name in pending

    fun clearNotice() { notice = null }
    fun clearDeleteError() { deleteError = null }

    suspend fun load() {
        val load = ++loads
        failed = false
        try {
            val loaded = source.projectSkills(project)
            // An answer from before a later write or refresh is stale.
            if (load == loads) skills = loaded
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
        } catch (_: Exception) {
            if (load == loads && skills == null) failed = true
        }
    }

    // PATCH {enabled}; the switch shows the new value while the write runs.
    suspend fun setEnabled(skill: ProjectSkill, enabled: Boolean) {
        if (skill.name in pending) return
        pending[skill.name] = enabled
        try {
            // Leaving the page does not stop a change that was sent.
            withContext(NonCancellable) {
                source.saveProjectSkill(project, skill.name, ProjectSkillEdit(enabled = enabled))
                skills = skills?.map { if (it.name == skill.name) it.copy(enabled = enabled) else it }
                onChanged()
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
            return
        } catch (e: Exception) {
            notice = Notice(Kind.UpdateFailed, skill.name, e.serverMessage)
        } finally {
            pending.remove(skill.name)
        }
        load()
    }

    // True closes the confirmation. A 404 also counts: someone else deleted it.
    suspend fun remove(name: String): Boolean {
        if (deleting) return false
        deleting = true
        deleteError = null
        val kind = try {
            source.deleteProjectSkill(project, name)
            Kind.Deleted
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
            return false
        } catch (e: Exception) {
            if ((e as? HttpFailure)?.status != 404) {
                deleteError = e
                return false
            }
            Kind.DeletedWhileEditing
        } finally {
            deleting = false
        }
        skills = skills?.filter { it.name != name }
        changed(kind)
        return true
    }

    // downloadSkillFile: the stored SKILL.md as {name}.md.
    suspend fun download(skill: ProjectSkill, save: (String, ByteArray) -> Unit) {
        if (downloading) return
        downloading = true
        try {
            save("${skill.name}.md", source.projectSkill(project, skill.name).content.toByteArray())
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            onExpired()
        } catch (e: Exception) {
            notice = Notice(Kind.DownloadFailed, message = e.serverMessage)
            if ((e as? HttpFailure)?.status == 404) load()
        } finally {
            downloading = false
        }
    }

    internal suspend fun changed(kind: Kind) {
        notice = Notice(kind)
        onChanged()
        load()
    }

    private val Exception.serverMessage get() = (this as? HttpFailure)?.apiMessage?.ifBlank { null }
}

// The editor's fields, validation, SKILL.md import and save, as iOS's
// SkillEditorModel and the web's SkillEditor.tsx. The saver keeps a draft
// across rotation and a killed process until it is saved or discarded.
internal class ProjectSkillEditor(
    private val list: ProjectSkillsModel,
    // Null: create. Otherwise the name of the skill being edited or viewed.
    val editing: String?,
) {
    enum class Field { Name, Description, Body, DisplayName }

    enum class Problem { Required, Pattern, Taken, DescriptionTooLarge, BodyRequired, ContentTooLarge, DisplayNameTooLong }

    sealed interface ImportStatus {
        // "Could not parse SKILL.md" with the parser's message.
        data class Parse(val message: String) : ImportStatus
        data object Empty : ImportStatus
        data object TooLarge : ImportStatus
        data object ReadFailed : ImportStatus
        data object Created : ImportStatus
        data object Edited : ImportStatus
        data object EditedInvocable : ImportStatus
    }

    internal data class Values(
        val name: String = "", val description: String = "", val body: String = "",
        val action: Boolean = false, val displayName: String = "", val modelInvocable: Boolean = true,
    )

    val isCreate = editing == null
    val isReadOnly = !list.canEdit

    var values by mutableStateOf(Values())
        private set
    var importText by mutableStateOf("")
        private set
    var importStatus by mutableStateOf<ImportStatus?>(null)
        private set
    var saving by mutableStateOf(false)
        private set
    var loadError by mutableStateOf<Exception?>(null)
        private set
    var submitError by mutableStateOf<Exception?>(null)
        private set

    // A save sends what it started with, so nothing changes until it ends.
    val canEdit get() = !isReadOnly && !saving

    // The values the editor opened with; null until an existing skill loads.
    private var opened by mutableStateOf(if (isCreate) Values() else null)
    val hasOpened get() = opened != null
    private var touched by mutableStateOf(emptySet<Field>())
    // A restored draft of an existing skill: loading sets only the baseline.
    private var restored = false

    fun edit(field: Field? = null, change: Values.() -> Values) {
        values = values.change()
        if (field != null) touched = touched + field
    }

    fun editImport(text: String) {
        importText = text
        importStatus = null
    }

    // Fills the fields from a full SKILL.md. On edit the name stays, and
    // automatic use changes only when the file sets it.
    fun importMarkdown() {
        if (importText.isBlank()) return
        val parsed = try {
            parseSkillMarkdown(importText)
        } catch (e: SkillMarkdownException) {
            importStatus = ImportStatus.Parse(e.message.orEmpty())
            return
        }
        values = values.copy(
            name = if (isCreate) parsed.name else values.name,
            description = parsed.description,
            body = parsed.body,
            // A new skill must not keep an earlier import's setting.
            modelInvocable = parsed.modelInvocable ?: (isCreate || values.modelInvocable),
        )
        touched = touched + setOf(Field.Name, Field.Description, Field.Body)
        importText = ""
        importStatus = when {
            isCreate -> ImportStatus.Created
            parsed.modelInvocable == null -> ImportStatus.Edited
            else -> ImportStatus.EditedInvocable
        }
    }

    // "Upload file": the same import as a paste. Null: the file is too large.
    fun importFile(data: ByteArray?) {
        if (!canEdit) return
        importStatus = null
        if (data == null) {
            importStatus = ImportStatus.TooLarge
            return
        }
        val content = try {
            data.decodeToString(throwOnInvalidSequence = true)
        } catch (_: CharacterCodingException) {
            return importFailed()
        }
        if (content.isBlank()) {
            importStatus = ImportStatus.Empty
            return
        }
        importText = content
        importMarkdown()
    }

    fun importFailed() { importStatus = ImportStatus.ReadFailed }

    val contentSizeBytes by derivedStateOf {
        skillContentBytes(buildSkillMarkdown(values.name, values.description, values.body))
    }

    // The web's validation, whether or not a field was touched.
    val errors: Map<Field, Problem> by derivedStateOf {
        val draft = values
        buildMap {
            val name = draft.name.trim()
            when {
                name.isEmpty() -> put(Field.Name, Problem.Required)
                !isValidSkillName(name) -> put(Field.Name, Problem.Pattern)
                isCreate && list.skills.orEmpty().any { it.name.equals(name, ignoreCase = true) } ->
                    put(Field.Name, Problem.Taken)
            }
            if (!isValidSkillDescription(draft.description)) put(Field.Description, Problem.DescriptionTooLarge)
            if (draft.body.isBlank()) put(Field.Body, Problem.BodyRequired)
            else if (contentSizeBytes > SKILL_MAX_SIZE_BYTES) put(Field.Body, Problem.ContentTooLarge)
            val label = draft.displayName.trim()
            if (draft.action && label.codePointCount(0, label.length) > SKILL_MAX_DISPLAY_NAME_CHARS)
                put(Field.DisplayName, Problem.DisplayNameTooLong)
        }
    }

    // A touched field's error, shown beside it.
    fun problem(field: Field): Problem? = if (field in touched) errors[field] else null

    val dirty get() = opened.let { it != null && it != values }
    val canSave get() = canEdit && dirty && errors.isEmpty()

    suspend fun load() {
        if (editing == null || opened != null) return
        loadError = null
        try {
            val detail = list.source.projectSkill(list.project, editing)
            // The stored name and description win over the frontmatter.
            val loaded = with(detail.skill) {
                Values(name, description, parseSkillMarkdown(detail.content).body, action, displayName, modelInvocable)
            }
            if (!restored) values = loaded
            opened = loaded
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            list.onExpired()
        } catch (e: Exception) {
            loadError = e
        }
    }

    // Saves and returns true when the editor should close.
    suspend fun submit(): Boolean {
        val opened = opened
        if (!canSave || opened == null) return false
        val name = values.name.trim()
        val description = values.description.trim()
        val body = values.body.trim()
        // A settings-only edit keeps the stored SKILL.md as written.
        val changed = isCreate || description != opened.description.trim() || body != opened.body
        saving = true
        submitError = null
        try {
            list.source.saveProjectSkill(list.project, editing, ProjectSkillEdit(
                content = if (changed) buildSkillMarkdown(name, description, body) else null,
                action = values.action,
                modelInvocable = values.modelInvocable,
                displayName = values.displayName.trim().takeIf { values.action },
            ))
            list.changed(if (isCreate) ProjectSkillsModel.Kind.Created else ProjectSkillsModel.Kind.Saved)
            return true
        } catch (e: CancellationException) {
            throw e
        } catch (_: SessionExpired) {
            list.onExpired()
            return false
        } catch (e: Exception) {
            if (!isCreate && (e as? HttpFailure)?.status == 404) {
                list.changed(ProjectSkillsModel.Kind.DeletedWhileEditing)
                return true
            }
            submitError = e
            return false
        } finally {
            saving = false
        }
    }

    companion object {
        fun saver(list: ProjectSkillsModel, editing: String?): Saver<ProjectSkillEditor, Any> = Saver(
            save = { editor ->
                with(editor.values) {
                    arrayListOf(name, description, body, action, displayName, modelInvocable, editor.importText,
                        ArrayList(editor.touched.map { it.name }), editor.hasOpened || editor.restored)
                }
            },
            restore = { state ->
                val saved = state as List<*>
                ProjectSkillEditor(list, editing).apply {
                    // Closed before the skill loaded: there is no draft to keep.
                    if (saved[8] == true) {
                        restored = true
                        values = Values(saved[0] as String, saved[1] as String, saved[2] as String, saved[3] as Boolean,
                            saved[4] as String, saved[5] as Boolean)
                        importText = saved[6] as String
                        touched = (saved[7] as List<*>).map { Field.valueOf(it as String) }.toSet()
                    }
                }
            },
        )
    }
}
