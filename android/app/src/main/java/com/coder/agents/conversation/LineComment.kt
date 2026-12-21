package com.coder.agents.conversation

import org.json.JSONObject

internal data class FileReference(val path: String, val first: Int, val last: Int, val content: String) {
    val title get() = if (first == last) "$path:L$first" else "$path:L$first-L$last"

    fun part(): JSONObject = JSONObject().put("type", "file-reference").put("file_name", path)
        .put("start_line", first).put("end_line", last).put("content", content)

    companion object {
        fun decode(part: JSONObject): FileReference? {
            val path = (part.opt("file_name") as? String)?.takeIf { it.isNotBlank() } ?: return null
            val first = part.optLong("start_line")
            val last = part.optLong("end_line")
            if (first !in 1..Int.MAX_VALUE || last !in first..Int.MAX_VALUE) return null
            val content = if (part.isNull("content")) "" else part.opt("content") as? String ?: return null
            return FileReference(path, first.toInt(), last.toInt(), content)
        }
    }
}

internal data class LineComment(val reference: FileReference, val note: String = "", val position: Int = 0)
