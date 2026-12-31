package com.coder.agents.files

import com.coder.agents.wire.shownText

internal fun fileNameText(text: String): String {
    val shown = shownText(text, file = false)
    var result: StringBuilder? = null
    var copied = 0
    for ((index, char) in shown.withIndex()) {
        if (char.isISOControl() || char == '\u2028' || char == '\u2029') {
            val builder = result ?: StringBuilder(shown.length).also { result = it }
            builder.append(shown, copied, index)
            builder.append('\uFFFD')
            copied = index + 1
        }
    }
    val builder = result ?: return shown
    builder.append(shown, copied, shown.length)
    return builder.toString()
}
