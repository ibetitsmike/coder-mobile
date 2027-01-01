package com.coder.agents.ui

import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

// Layout runs on the main thread, and above these lengths one text can freeze the screen.
internal const val messageLimit = 100_000
internal const val codeLimit = 64_000
private const val longestLastLine = 2_000
private const val lineLimit = 10_000
// Android refuses a larger text for the clipboard. It allows about one MiB, with two bytes for each unit.
private const val clipboardLimit = 400_000

/**
 * Where a text stops to show: at the end of the line that reaches `limit`, unless that line is very long, or after
 * 10,000 lines.
 * The place does not move when more text arrives.
 */
internal fun shownLength(text: CharSequence, limit: Int): Int {
    val end = minOf(text.length, limit + longestLastLine)
    var lines = 0
    for (index in 0 until end) {
        val ends = text[index] == '\n' || text[index] == '\r' && text.getOrNull(index + 1) != '\n'
        if (ends && (++lines == lineLimit || index >= limit)) return index
    }
    return if (end < text.length && text[end - 1].isHighSurrogate()) end - 1 else end
}

/** Empty lines at the end are not worth a notice. */
internal fun hidesText(text: CharSequence, shown: Int) = (shown until text.length).any { !text[it].isWhitespace() }

/** `copied` is the text that a copy button next to this line copies. */
@Composable
internal fun RestTooLong(copied: String?, modifier: Modifier = Modifier) {
    val all = copied != null && copied.length <= clipboardLimit
    DisableSelection {
        Text(stringResource(if (all) R.string.text_too_long_copy else R.string.text_too_long), modifier,
            style = CoderTheme.type.bodySmall, color = CoderTheme.colors.contentSecondary)
    }
}
