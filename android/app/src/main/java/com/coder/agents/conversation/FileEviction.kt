package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

internal fun JSONArray?.referencedChatFiles(): List<String> = buildList {
    val parts = this@referencedChatFiles ?: return@buildList
    for (i in 0 until parts.length()) {
        val part = parts.optJSONObject(i) ?: continue
        when (part.string("type")) {
            "file" -> part.string("file_id").takeIf { it.isNotEmpty() }?.let(::add)
            "tool-result" -> {
                val result = part.optJSONObject("result") ?: continue
                result.string("recording_file_id").takeIf { it.isNotEmpty() }?.let(::add)
                result.string("thumbnail_file_id").takeIf { it.isNotEmpty() }?.let(::add)
            }
        }
    }
}

internal fun JSONObject.linkedChatFiles(): Set<String>? {
    val files = optJSONArray("files") ?: return null
    return buildSet {
        for (i in 0 until files.length()) {
            val id = files.optJSONObject(i).string("id").takeIf { it.isNotBlank() } ?: return null
            add(id)
        }
    }
}

internal fun evictedChatFiles(referenced: List<String>, linked: Set<String>?): Set<String> {
    if (linked.isNullOrEmpty()) return emptySet()
    val newestLinked = referenced.indexOfLast { it in linked }
    if (newestLinked <= 0) return emptySet()
    return referenced.subList(0, newestLinked).filterTo(HashSet()) { it !in linked }
}
