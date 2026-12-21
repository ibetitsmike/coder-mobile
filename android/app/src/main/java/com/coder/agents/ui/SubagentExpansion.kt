package com.coder.agents.ui

import androidx.compose.runtime.mutableStateSetOf
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.chat

internal class SubagentExpansion {
    private val expanded = mutableStateSetOf<String>()
    private var resolvedId: String? = null

    fun isExpanded(parent: String): Boolean = parent in expanded

    fun toggle(parent: String) {
        if (parent in expanded) expanded.remove(parent) else expanded.add(parent)
    }

    fun select(id: String?, rows: List<ChatSummary>?) {
        if (id == resolvedId) return
        // Retry a missing child as pages arrive, but never undo a manual collapse on a watch update.
        resolvedId = null
        val selected = rows?.chat(id ?: return) ?: return
        selected.parentId?.let { expanded.add(it) }
        resolvedId = id
    }
}
