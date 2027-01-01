package com.coder.agents.conversation

import android.content.Context
import com.coder.agents.auth.CredentialStore
import com.coder.agents.wire.optional
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

/** New chat's draft can hold uploads and skills that only its organization has. */
internal data class SavedDraft(val draft: ComposerDraft = ComposerDraft(), val organization: String? = null)

// One encrypted document per signed-in deployment. Never persist temporary URI grants or local file bytes.
internal class ChatDraftStore(
    private val read: suspend () -> JSONObject?,
    private val write: suspend (JSONObject?) -> Unit,
) {
    private val lock = Mutex()
    private var contents: JSONObject? = null
    @Volatile private var closed = false

    private suspend fun <T> access(block: suspend (JSONObject) -> T): T? = lock.withLock {
        if (closed) return null
        try {
            val data = contents ?: (read() ?: JSONObject()).also { contents = it }
            block(data)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // A failed local save must not prevent a chat from opening or a turn from being sent.
            null
        }
    }

    suspend fun load(id: String): ComposerDraft? = find(id)?.draft

    suspend fun find(id: String): SavedDraft? = access { data ->
        data.optJSONObject(id)?.let { SavedDraft(it.restoreDraft(), it.optional("organization")) }
    }

    suspend fun save(id: String, draft: ComposerDraft, organization: String? = null) {
        access { data ->
            val saved = draft.snapshot()?.put("organization", organization)
            if (saved == null && !data.has(id)) return@access
            data.put(id, saved)
            write(data.takeIf { it.length() != 0 })
        }
    }

    suspend fun clear() {
        closed = true
        lock.withLock {
            contents = null
            write(null)
        }
    }
}

/** One store per account for as long as the app runs, so a save that comes late cannot undo the end of an account. */
internal class DraftStores(
    private val read: suspend (String) -> JSONObject?,
    private val write: suspend (String, JSONObject?) -> Unit,
) {
    private val stores = ConcurrentHashMap<String, ChatDraftStore>()

    fun of(key: String): ChatDraftStore = stores.computeIfAbsent(key) { ChatDraftStore({ read(key) }, { write(key, it) }) }

    suspend fun end(key: String) {
        val store = of(key)
        stores.remove(key, store)
        store.clear()
    }

    companion object {
        private var instance: DraftStores? = null

        @Synchronized
        fun get(context: Context): DraftStores = instance ?: CredentialStore(context.applicationContext).let { files ->
            DraftStores(files::read, files::write).also { instance = it }
        }
    }
}

private fun ComposerDraft.snapshot(): JSONObject? {
    val attachments = (files + parked).mapNotNull { file ->
        val result = file.result ?: return@mapNotNull null
        result.part().apply {
            if (result is UploadedFile.Chat) put("name", file.info?.name).put("media_type", file.info?.media)
        }
    }
    if (text.isEmpty() && comments.isEmpty() && attachments.isEmpty()) return null
    return JSONObject().put("text", text).put("model", model).put("effort", effort)
        .put("files", JSONArray(attachments))
        .put("skills", JSONArray(skills.map { it.part().put("alias", it.alias).put("start", it.start) }))
        .put("comments", JSONArray(comments.map { it.reference.part().put("position", it.position).put("note", it.note) }))
}

private fun JSONObject.restoreDraft(): ComposerDraft {
    val skills = objects("skills").map { item ->
        val source = SkillSource.entries.first { it.prefix == item.getString("skill_source") }
        SkillInvocation(item.getInt("start"), item.getString("alias"), source, item.getString("skill_name"))
    }
    val comments = objects("comments").map { item ->
        LineComment(requireNotNull(FileReference.decode(item)), item.getString("note"), item.getInt("position"))
    }
    val text = getString("text")
    // Validate chip ranges before passing them to the editor's visual transformation.
    TurnInput(text, skills = skills, comments = comments).composerParts()
    return ComposerDraft(text, optional("model"), optional("effort"), getJSONArray("files").editableDraft()?.files.orEmpty(),
        skills, comments = comments)
}
