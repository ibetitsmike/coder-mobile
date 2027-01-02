package com.coder.agents.chats

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.setValue
import com.coder.agents.wire.isInvisible
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import kotlinx.coroutines.CancellationException
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

// /api/experimental/organizations/{org}/chats/projects/{id}/instructions
// (api.ts:3406-3438).
internal class ProjectInstructionsRequests(origin: HttpUrl, project: ChatProject) {
    val url = origin.projectUrl(project).newBuilder().addPathSegment("instructions").build()

    // The raw draft: the server normalizes it.
    fun save(instructions: String): Request =
        Request.Builder().url(url).put(JSONObject().put("instructions", instructions).jsonBody()).build()

    fun delete(): Request = Request.Builder().url(url).delete().build()
}

internal fun decodeProjectInstructions(body: String): String = JSONObject(body).optional("instructions").orEmpty()

// sanitizePromptText (invisibleUnicode.ts): the text as the server stores it,
// to tell whether a draft would be blank or unchanged once saved.
internal fun sanitizePrompt(text: String): String = text.replace(Regex("\\r\\n?"), "\n").filterNot(Char::isInvisible)
    .split("\n").joinToString("\n") { it.trimEnd(::isGoSpace) }
    .replace(Regex("\\n{3,}"), "\n\n").trim(::isGoSpace)

// Go's unicode.IsSpace.
private fun isGoSpace(char: Char) = char in '\t'..'\r' || char == '\u0085' || Character.isSpaceChar(char)

internal interface ProjectInstructionsSource {
    suspend fun projectInstructions(project: ChatProject): String
    // Returns the text as stored.
    suspend fun saveProjectInstructions(project: ChatProject, instructions: String): String
    suspend fun deleteProjectInstructions(project: ChatProject)
}

// The project's saved instructions, for the project page and its editor.
internal class ProjectInstructionsModel(
    val source: ProjectInstructionsSource,
    val project: ChatProject,
) {
    // Null while nothing loaded yet; a failed refresh keeps the last text.
    var saved by mutableStateOf<String?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    private var loads = 0

    suspend fun load() {
        val load = ++loads
        failed = false
        try {
            val loaded = source.projectInstructions(project)
            // An answer from before a save is stale.
            if (load == loads) saved = loaded
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (load == loads && saved == null) failed = true
        }
    }

    fun changed(text: String) {
        loads++
        failed = false
        saved = text
    }
}

/** Drafts whose page gave way without Back, for example to a row of the list. They show when it opens again. */
internal class ProjectInstructionsDrafts {
    private val kept = mutableMapOf<String, Pair<String, String>>()

    fun open(model: ProjectInstructionsModel): ProjectInstructionsEditor = kept[model.project.id]
        ?.let { (base, draft) -> ProjectInstructionsEditor(model, base, draft) } ?: ProjectInstructionsEditor(model)

    fun keep(project: String, editor: ProjectInstructionsEditor) {
        if (editor.dirty) kept[project] = editor.base to editor.draft else kept -= project
    }
}

// The editor's draft (ProjectInstructionsDialog.tsx). The saver keeps it across
// rotation and a killed process until it is saved or discarded.
internal class ProjectInstructionsEditor(
    private val model: ProjectInstructionsModel,
    base: String = model.saved.orEmpty(),
    draft: String = base,
) {
    // The saved text the draft started from. It moves only when the user
    // resolves a conflict.
    var base by mutableStateOf(base)
        private set
    var draft by mutableStateOf(draft)
        private set
    var saving by mutableStateOf(false)
        private set
    var deleting by mutableStateOf(false)
        private set
    var saveError by mutableStateOf<Exception?>(null)
        private set
    var deleteError by mutableStateOf<Exception?>(null)
        private set

    val busy get() = saving || deleting
    val isEditing get() = base.isNotEmpty()
    private val normalized by derivedStateOf { sanitizePrompt(this.draft) }

    // Someone else saved a different text while the editor was open.
    val conflict by derivedStateOf {
        val saved = model.saved
        saved != null && saved != this.base && sanitizePrompt(saved) != normalized
    }
    val dirty get() = normalized != sanitizePrompt(base) && normalized != sanitizePrompt(model.saved.orEmpty())
    val canSave get() = model.saved != null && normalized.isNotEmpty() && dirty && !conflict && !busy
    val canDelete get() = model.saved != null && isEditing && !conflict && !busy

    fun edit(text: String) {
        draft = text
        clearErrors()
    }

    // The draft will replace the newer text.
    fun keepDraft() { base = model.saved.orEmpty() }

    fun loadLatest() {
        base = model.saved.orEmpty()
        draft = base
        clearErrors()
    }

    private fun clearErrors() {
        saveError = null
        deleteError = null
    }

    // Both return true when the editor should close.
    suspend fun save(): Boolean {
        if (!canSave) return false
        clearErrors()
        saving = true
        try {
            return write({ saveError = it }) { model.source.saveProjectInstructions(model.project, draft) }
        } finally {
            saving = false
        }
    }

    suspend fun delete(): Boolean {
        if (!canDelete) return false
        clearErrors()
        deleting = true
        try {
            return write({ deleteError = it }) {
                model.source.deleteProjectInstructions(model.project)
                ""
            }
        } finally {
            deleting = false
        }
    }

    private suspend fun write(onError: (Exception) -> Unit, request: suspend () -> String): Boolean = try {
        model.changed(request())
        true
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        onError(e)
        false
    }

    companion object {
        fun saver(model: ProjectInstructionsModel): Saver<ProjectInstructionsEditor, Any> = Saver(
            save = { arrayListOf(it.base, it.draft) },
            restore = { state ->
                val (base, draft) = state as List<*>
                ProjectInstructionsEditor(model, base as String, draft as String)
            },
        )
    }
}
