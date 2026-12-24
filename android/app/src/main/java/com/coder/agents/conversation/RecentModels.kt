package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

private const val keptModels = 3

/**
 * The models the user last sent a message with on this device, newest first (DECISIONS D89-2).
 * IDs are unique across deployments, so those of another one match nothing.
 */
internal class RecentModels(userId: String = "", read: (String) -> String? = { null }, private val save: (String, String?) -> Unit = { _, _ -> }) {
    private val key = "coder.recent-models.$userId"
    var ids by mutableStateOf(read(key).orEmpty().split('\n').filter { it.isNotEmpty() })
        private set

    /** Call only once a message went out with the model. Every open chat calls this, from its own thread. */
    @Synchronized
    fun record(id: String?) {
        if (id.isNullOrEmpty()) return
        ids = (listOf(id) + ids.filter { it != id }).take(keptModels)
        save(key, ids.joinToString("\n"))
    }
}

internal fun List<ChatModel>.recent(ids: List<String>) = ids.mapNotNull { id -> firstOrNull { it.id == id } }
