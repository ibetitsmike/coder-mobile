package com.coder.agents.wire

// Android's parser overflows the stack somewhere above 500 levels. The server's own limit is 10,000.
private const val maxJsonDepth = 200

/** Empty when JSON is nested too deeply to parse, so the caller sees a broken response. */
internal fun String.parseableJson(): String {
    if (trimStart().firstOrNull() !in setOf('{', '[')) return this
    var depth = 0
    var quoted = false
    var escaped = false
    for (c in this) when {
        escaped -> escaped = false
        quoted -> if (c == '\\') escaped = true else if (c == '"') quoted = false
        c == '"' -> quoted = true
        c == '{' || c == '[' -> if (++depth > maxJsonDepth) return ""
        c == '}' || c == ']' -> depth--
    }
    return this
}
