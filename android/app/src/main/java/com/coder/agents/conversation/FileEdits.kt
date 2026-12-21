package com.coder.agents.conversation

import org.json.JSONObject

internal data class FileEdit(val search: String, val replace: String)

internal fun JSONObject.fileEdits(): List<FileEdit> = objects("edits").mapNotNull { edit ->
    val search = (edit.opt("old_text") as? String) ?: (edit.opt("search") as? String)
    val replace = (edit.opt("new_text") as? String) ?: (edit.opt("replace") as? String)
    if (search.isNullOrEmpty() || replace == null) null else FileEdit(search, replace)
}

internal fun serverEditDiffs(result: JSONObject?): Map<String, String> {
    val diffs = linkedMapOf<String, String>()
    for (file in result.objects("files")) {
        val path = file.string("path").trim()
        if (path.isEmpty() || path in diffs) continue
        diffs[path] = file.string("diff")
    }
    return diffs
}
