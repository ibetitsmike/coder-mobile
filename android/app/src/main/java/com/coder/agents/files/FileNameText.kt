package com.coder.agents.files

import com.coder.agents.wire.shownText

internal fun fileNameText(text: String): String {
    val shown = shownText(text)
    return buildString(shown.length) {
        for ((index, char) in shown.withIndex()) append(if (char.isISOControl() || char == '\u2028' || char == '\u2029' ||
            char in '\u202a'..'\u202e' || char in '\u2066'..'\u2069' || index == 0 && char == '\uFEFF') '\uFFFD' else char)
    }
}
