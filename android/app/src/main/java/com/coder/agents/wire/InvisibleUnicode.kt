package com.coder.agents.wire

// The invisible characters of invisibleUnicode.ts, which mirrors the server's
// sanitize.go. ZWNJ (U+200C) is left out: Persian, Urdu and Kurdish need it.
internal fun Char.isInvisible(): Boolean = when (code) {
    0x00ad, 0x034f, 0x061c, 0x180e, 0xfeff,
    0x200b, in 0x200d..0x200f, in 0x202a..0x202e, in 0x2060..0x2064,
    in 0x2066..0x206f, in 0xfff9..0xfffb -> true
    else -> false
}

/** UTF-16 offsets of characters that are hidden in diffs, code and paths. */
internal fun hiddenCharacterOffsets(text: String): IntArray {
    val offsets = mutableListOf<Int>()
    scanHidden(text) { start, _ -> offsets += start }
    return offsets.toIntArray()
}

internal fun countInvisibleCharacters(text: String): Int = hiddenCharacterOffsets(text).size

/** Replace every UTF-16 unit of a hidden character, preserving all offsets. */
internal fun shownText(text: String): String = hiddenText(text, replace = true)

/** Remove hidden characters from text received from another app or a link. */
internal fun withoutHidden(text: String): String = hiddenText(text, replace = false)

private fun hiddenText(text: String, replace: Boolean): String {
    var result: StringBuilder? = null
    var copied = 0
    scanHidden(text) { start, end ->
        val builder = result ?: StringBuilder(text.length).also { result = it }
        builder.append(text, copied, start)
        if (replace) repeat(end - start) { builder.append('\uFFFD') }
        copied = end
    }
    val builder = result ?: return text
    builder.append(text, copied, text.length)
    return builder.toString()
}

// The server sanitizer uses isInvisible above. Display and sharing need the
// contextual rule instead, including the characters that form emoji sequences.
private fun scanHidden(text: String, onHidden: (start: Int, end: Int) -> Unit) {
    var index = 0
    var previous = -1
    var beforePrevious = -1
    var previousHidden = false
    var flagStart = -1
    var flagEnd = -1
    while (index < text.length) {
        val start = index
        val codePoint = text.codePointAt(index)
        index += Character.charCount(codePoint)
        if (start >= flagEnd) {
            flagStart = -1
            flagEnd = -1
        }
        if (codePoint == 0x1f3f4) {
            val end = validFlagEnd(text, index)
            if (end >= 0) {
                flagStart = index
                flagEnd = end
            }
        }
        val inFlag = start >= flagStart && start < flagEnd
        val hidden = if (inFlag || codePoint < 0x00ad) false else when {
            codePoint == 0xfeff -> start != 0 && previous != '\n'.code
            codePoint in 0xe0000..0xe007f -> true
            isVariationSelector(codePoint) -> !variationSelectorAllowed(previous, previousHidden)
            codePoint == 0x200d -> !joinerAllowed(text, index, previous, beforePrevious)
            isHiddenBase(codePoint) -> true
            else -> false
        }
        if (hidden) onHidden(start, index)
        beforePrevious = previous
        previous = codePoint
        previousHidden = hidden
    }
}

private fun isHiddenBase(codePoint: Int): Boolean = when (codePoint) {
    0x00ad, 0x034f, 0x061c, 0x180e,
    0x200b, in 0x200e..0x200f, in 0x202a..0x202e, in 0x2060..0x2064,
    in 0x2066..0x206f, in 0xfff9..0xfffb -> true
    else -> false
}

private fun validFlagEnd(text: String, start: Int): Int {
    var cursor = start
    var count = 0
    while (cursor < text.length) {
        val codePoint = text.codePointAt(cursor)
        if (codePoint !in 0xe0030..0xe0039 && codePoint !in 0xe0061..0xe007a) break
        count++
        if (count > 6) return -1
        cursor += Character.charCount(codePoint)
    }
    if (count !in 3..6 || cursor >= text.length || text.codePointAt(cursor) != 0xe007f) return -1
    return cursor + Character.charCount(0xe007f)
}

private fun isVariationSelector(codePoint: Int): Boolean =
    codePoint in 0xfe00..0xfe0f || codePoint in 0xe0100..0xe01ef

private fun variationSelectorAllowed(previous: Int, previousHidden: Boolean): Boolean =
    previous >= 0 && !previousHidden && !isWhiteSpace(previous) && previous != 0xfeff &&
        !isVariationSelector(previous)

private fun joinerAllowed(text: String, next: Int, previous: Int, beforePrevious: Int): Boolean {
    val following = if (next < text.length) text.codePointAt(next) else -1
    val emojiBefore = isEmoji(previous) || previous in 0xfe00..0xfe0f && isEmoji(beforePrevious)
    if (isEmoji(following) && emojiBefore) return true
    val script = previous in 0x0600..0x08ff || previous in 0x0900..0x0dff ||
        previous in 0x1800..0x18af || previous in 0xfb50..0xfdff || previous in 0xfe70..0xfefc
    return script && isLetterOrCombiningMark(previous)
}

private fun isEmoji(codePoint: Int): Boolean =
    codePoint in 0x1f000..0x1faff || codePoint in 0x2190..0x21ff ||
        codePoint in 0x2600..0x27bf || codePoint in 0x2b00..0x2bff

private fun isLetterOrCombiningMark(codePoint: Int): Boolean {
    if (Character.isLetter(codePoint)) return true
    return when (Character.getType(codePoint)) {
        Character.NON_SPACING_MARK.toInt(), Character.COMBINING_SPACING_MARK.toInt(), Character.ENCLOSING_MARK.toInt() -> true
        else -> false
    }
}

private fun isWhiteSpace(codePoint: Int): Boolean =
    Character.isWhitespace(codePoint) || Character.isSpaceChar(codePoint)
