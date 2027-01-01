package com.coder.agents.wire

// Android's parser overflows the stack somewhere above 500 levels. The server's own limit is 10,000.
private const val maxJsonDepth = 64

/** Stands for a part that was nested too deeply. Never send it back to the server as the original. */
internal const val deepPart = "[nested too deeply]"

/** The same JSON with [deepPart] in place of each object or list below the deepest level that is read. */
internal fun String.parseableJson(): String {
    if (trimStart().firstOrNull() !in setOf('{', '[')) return this
    var result: StringBuilder? = null
    var copied = 0
    var depth = 0
    var quoted = false
    var escaped = false
    for ((index, c) in withIndex()) when {
        escaped -> escaped = false
        quoted -> if (c == '\\') escaped = true else if (c == '"') quoted = false
        c == '"' -> quoted = true
        c == '{' || c == '[' -> if (++depth == maxJsonDepth + 1) {
            result = (result ?: StringBuilder()).append(this, copied, index).append('"').append(deepPart).append('"')
            copied = length
        }
        c == '}' || c == ']' -> if (depth-- == maxJsonDepth + 1) copied = index + 1
    }
    return result?.append(this, copied, length)?.toString() ?: this
}
