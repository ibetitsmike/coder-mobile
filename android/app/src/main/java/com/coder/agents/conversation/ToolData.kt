package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal fun JSONObject?.string(key: String) = (this?.opt(key) as? String).orEmpty()

// Match JavaScript truthiness before coercion: numeric zero is absent, but the string "0" is an error.
internal fun JSONObject.toolError(): Any? = opt("error")?.takeUnless {
    it == JSONObject.NULL || it == "" || it == false || it is Number && it.toDouble() == 0.0
}

/** Null for text that is not JSON. Android's parser overflows the stack when the text is nested too deeply. */
internal inline fun <T : Any> parsedOrNull(parse: () -> T?): T? = try {
    parse()
} catch (_: JSONException) {
    null
} catch (_: StackOverflowError) {
    null
}

internal fun Payload?.fields(): JSONObject? {
    if (this == null || !raw.trimStart().startsWith('{')) return null
    parsedOrNull { JSONObject(raw) }?.let { return it }
    if (!acceptsDelta) return null
    // A streamed command can be useful before the closing quote or brace arrives.
    var quoted = false
    var escaped = false
    var lastField = -1
    var depth = 0
    raw.forEachIndexed { index, c ->
        when {
            escaped -> escaped = false
            quoted && c == '\\' -> escaped = true
            c == '"' -> quoted = !quoted
            quoted -> Unit
            c == '{' || c == '[' -> depth++
            c == '}' || c == ']' -> depth--
            c == ',' && depth == 1 -> lastField = index
        }
    }
    val partial = raw.dropLast(if (escaped) 1 else 0) + (if (quoted) "\"" else "") + "}"
    if (depth == 1) parsedOrNull { JSONObject(partial) }?.let { return it }
    return if (lastField < 0) null else parsedOrNull { JSONObject(raw.take(lastField) + "}") }
}

internal fun JSONObject?.objects(key: String): List<JSONObject> {
    val rows = this?.optJSONArray(key) ?: return emptyList()
    return (0 until rows.length()).mapNotNull(rows::optJSONObject)
}

internal fun JSONObject.array(key: String): JSONArray? = when (val raw = opt(key)) {
    is JSONArray -> raw
    is String -> try { JSONArray(raw) } catch (_: JSONException) { null }
    else -> null
}

internal fun JSONObject.stringList(key: String): List<String>? {
    val values = array(key) ?: return null
    return List(values.length()) { (values.opt(it) as? String)?.trim() ?: return null }.filter { it.isNotEmpty() }
}
