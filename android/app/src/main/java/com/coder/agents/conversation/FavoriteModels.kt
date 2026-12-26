package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.jsonBody
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import okhttp3.Request

/** The account's starred models, shared by every composer (useFavoriteModels.ts). */
internal class FavoriteModels(private val session: Session, private val scope: CoroutineScope) {
    private class Change(val id: String, val star: Boolean)

    private val url = session.account.origin.userPreferences
    private val writes = Mutex()
    private var saved by mutableStateOf<List<String>?>(null)
    private var pending by mutableStateOf<List<Change>>(emptyList())
    var loadFailed by mutableStateOf(false)
        private set
    var saveFailed by mutableStateOf(false)
        private set

    /** Null until they load, and on a server that has none. Then no model shows a star. */
    val ids get() = saved?.let { pending.fold(it) { ids, change -> ids.with(change) } }

    suspend fun load() {
        saveFailed = false
        if (pending.isNotEmpty()) return
        val previous = saved
        val loaded = optionalRequest { JSONObject(session.get(url)) }
        // A change made in the meantime is newer.
        if (pending.isNotEmpty() || previous !== saved) return
        loadFailed = loaded == null
        if (loaded != null) saved = loaded.favorites()
    }

    fun toggle(id: String) {
        val change = Change(id, id !in (ids ?: return))
        pending = pending + change
        saveFailed = false
        scope.launch {
            try {
                writes.withLock { save(change) }
            } finally {
                pending = pending - change
            }
        }
    }

    // The server replaces the whole list, so each change starts from the current one.
    private suspend fun save(change: Change) {
        val done = optionalRequest {
            val current = JSONObject(session.get(url)).favorites()
            saved = if (current == null) null else {
                val body = JSONObject().put("favorite_model_ids", JSONArray(current.with(change)))
                JSONObject(session.request(Request.Builder().url(url).put(body.jsonBody()).build())).favorites()
            }
        }
        if (done == null) saveFailed = true
    }

    private fun List<String>.with(change: Change) = if (change.star) (this + change.id).distinct() else this - change.id
    private fun JSONObject.favorites() = optJSONArray("favorite_model_ids")?.strings()
}
