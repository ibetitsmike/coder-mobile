package com.coder.agents.conversation

import org.commonmark.ext.footnotes.FootnoteReference
import org.commonmark.ext.gfm.strikethrough.Strikethrough
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.node.*
import java.util.regex.Pattern

private const val PREVIEW_MAX_GRAPHEMES = 100
private const val PARSED_SOURCE_MAX_LENGTH = PREVIEW_MAX_GRAPHEMES * 4

internal data class ThinkingTitle(
    val body: String,
    val heading: String? = null,
    val preview: String? = null,
) {
    val hasBody = body.any { !it.isJsWhitespace() }
}

private class Line(val text: String, val start: Int, val nextStart: Int)
private class HeadingMatch(val title: String, val start: Int, val end: Int)

// Android copies the whole text for each match of a Regex, so finding every line that way takes quadratic time.
private fun lines(text: String) = sequence {
    var start = 0
    while (start < text.length) {
        val end = text.indexOfAny(charArrayOf('\r', '\n'), start).let { if (it < 0) text.length else it }
        val next = minOf(text.length, if (text.startsWith("\r\n", end)) end + 2 else end + 1)
        yield(Line(text.substring(start, end), start, next))
        start = next
    }
}

// JavaScript trims the BOM but not Kotlin's extra file separators.
internal fun Char.isJsWhitespace(): Boolean =
    this == '\uFEFF' || (isWhitespace() && this !in '\u001C'..'\u001F')

private fun plainText(node: Node, source: String): String {
    val raw = buildString { nodeText(node, source) }
    return buildString {
        var space = false
        for (c in raw) {
            if (c.isJsWhitespace()) {
                space = isNotEmpty()
            } else {
                if (space) append(' ')
                append(c)
                space = false
            }
        }
    }
}

internal fun markdownText(source: String): String = source.split(Regex("\\r\\n?|\\n"))
    .joinToString("\n") { line -> plainText(parseChatMarkdown(line), line) }.trim()

private fun StringBuilder.nodeText(node: Node, source: String) {
    when (node) {
        is Text -> append(node.literal)
        is Code -> append(node.literal)
        is HtmlInline -> append(node.literal)
        is HtmlBlock -> append(node.literal)
        is FencedCodeBlock -> append(node.literal)
        is IndentedCodeBlock -> append(node.literal)
        is SoftLineBreak, is HardLineBreak -> append(' ')
        is FootnoteReference -> append("[^${node.label}]")
        else -> {
            val inline = node is Paragraph || node is Heading || node is Emphasis || node is StrongEmphasis ||
                node is Strikethrough || node is Link || node is Image || node is TableCell
            var number = (node as? OrderedList)?.markerStartNumber ?: 1
            var child = node.firstChild
            while (child != null) {
                if (!inline && child.previous != null) append(' ')
                if (child is ListItem) {
                    append(if (node is OrderedList) "${number++}. " else "- ")
                    child.takeTaskMarker(source)?.let { append(if (it) "[x] " else "[ ] ") }
                }
                nodeText(child, source)
                child = child.next
            }
        }
    }
}

private val FENCE_OPEN = Pattern.compile("^ {0,3}(`{3,}|~{3,})")
private val FENCE_CLOSE = Pattern.compile("^ {0,3}(`{3,}|~{3,})[ \\t]*$")
private val ATX_HEADING = Pattern.compile("^ {0,3}#{1,6}(?:[ \\t]|$)")
private val SETEXT_UNDERLINE = Pattern.compile("^ {0,3}(=+|-+)[ \\t]*$")

private fun parseHeadingCandidate(markdown: String): Node? =
    if (markdown.length > PARSED_SOURCE_MAX_LENGTH) null else parseChatMarkdown(markdown)

private val firstPerson = Regex("""^(I|I'm|I’m|We|We're|We’re|Let's|Let’s)\b""")

private fun paragraphHeading(line: Line, text: String): String? {
    val document = parseHeadingCandidate(line.text) ?: return null
    val paragraph = document.firstChild as? Paragraph ?: return null
    val first = paragraph.firstChild
    val emphasized = first is StrongEmphasis && first.next == null
    if (!emphasized) {
        val body = (line.nextStart until text.length).firstOrNull { !text[it].isJsWhitespace() } ?: return null
        if (text.indexOfAny(charArrayOf('\r', '\n'), line.nextStart) !in line.nextStart until body) return null
    }
    val heading = plainText(if (emphasized) first else paragraph, line.text)
    if (heading.length !in 1..96 || heading.count { it == ' ' } >= 12 || heading.last() in ".!?") return null
    if (heading.first() in 'a'..'z' || firstPerson.containsMatchIn(heading)) return null
    return heading
}

private fun findHeading(text: String): HeadingMatch? {
    var fence: String? = null
    var candidate: Line? = null
    val first = text.indexOfFirst { !it.isJsWhitespace() }
    if (first < 0) return null
    for (line in lines(text)) {
        val active = fence
        if (active != null) {
            val close = FENCE_CLOSE.matcher(line.text)
            if (close.matches() && close.group(1).orEmpty().startsWith(active)) fence = null
            continue
        }
        val open = FENCE_OPEN.matcher(line.text)
        if (open.lookingAt()) {
            fence = open.group(1)
            candidate = null
            continue
        }
        if (ATX_HEADING.matcher(line.text).lookingAt()) {
            val root = parseHeadingCandidate(line.text) ?: return null
            val heading = plainText(root, line.text)
            if (heading.isNotEmpty()) return HeadingMatch(heading, line.start, line.nextStart)
        }
        if (first in line.start until line.nextStart) {
            paragraphHeading(line, text)?.let { return HeadingMatch(it, line.start, line.nextStart) }
        }
        val pending = candidate
        if (pending != null && SETEXT_UNDERLINE.matcher(line.text).matches()) {
            val underline = line.text.trim().take(3)
            val cut = sliceAtGraphemeBoundary(pending.text, PARSED_SOURCE_MAX_LENGTH - underline.length - 1)
            val block = parseChatMarkdown("$cut\n$underline").firstChild
            if (block is Heading) {
                if (cut != pending.text) return null
                val heading = plainText(block, cut)
                if (heading.isNotEmpty()) return HeadingMatch(heading, pending.start, line.nextStart)
            }
        }
        candidate = if (line.text.any { !it.isJsWhitespace() }) line else null
    }
    return null
}

private fun lowercaseSentenceStart(text: String): String {
    val match = Regex("^[A-Za-z]+\\b").find(text) ?: return text
    val word = match.value
    if (!Regex("^[A-Z][a-z]+$").matches(word)) return text
    return word[0].lowercaseChar() + text.substring(1)
}

private fun removeHeading(text: String, heading: HeadingMatch): String {
    val before = text.substring(0, heading.start)
    val body = before + text.substring(heading.end)
    if (before.any { !it.isJsWhitespace() }) return body
    return body.trimStart(Char::isJsWhitespace)
}

private fun headingInProgress(text: String): Boolean {
    val trimmed = text.trimStart(Char::isJsWhitespace)
    if (!trimmed.startsWith("**") && !trimmed.startsWith("__")) return false
    return trimmed.indexOf(trimmed.take(2), 2) < 0 &&
        trimmed.none { it == '\r' || it == '\n' || it == '\u2028' || it == '\u2029' }
}

private val partialLink = Regex("""(!?)\[([^\[\]\n]*)\]\([^)\n]*$""")
private val openingMarker = Regex("""(?<![\p{L}\p{N}\\*_~`])(\*{1,3}|_{1,3}|~~|`+)(?=[^\s*_~`])""")

private fun repairTrailingMarkup(document: Node) {
    val last = document.lastChild as? Paragraph ?: return
    val tail = last.lastChild as? Text ?: return
    val value = partialLink.replace(tail.literal) { if (it.groupValues[1].isEmpty()) it.groupValues[2] else "" }
    tail.literal = openingMarker.replace(value) { match ->
        if (value.indexOf(match.value, match.range.last + 1) == -1) "" else match.value
    }
}

private fun previewTitle(text: String, streaming: Boolean): String {
    if (streaming && headingInProgress(text)) return ""
    val source = sliceAtGraphemeBoundary(text, PARSED_SOURCE_MAX_LENGTH)
    val cut = source.length < text.length
    val document = parseChatMarkdown(source)
    if (streaming || cut) repairTrailingMarkup(document)
    val preview = plainText(document, source)
    val title = sliceGraphemes(preview, PREVIEW_MAX_GRAPHEMES)
    if (preview.isEmpty() || (title == preview && !cut)) return preview
    return "${title.trimEnd(' ')}…"
}

internal fun thinkingTitle(text: String, streaming: Boolean): ThinkingTitle {
    val heading = findHeading(text)
    if (heading == null) {
        val preview = previewTitle(text, streaming)
        if (preview.isEmpty()) return ThinkingTitle(text)
        return ThinkingTitle(text, preview = preview)
    }
    return ThinkingTitle(removeHeading(text, heading), heading = lowercaseSentenceStart(heading.title))
}

private fun sliceAtGraphemeBoundary(text: String, maxLength: Int): String {
    if (maxLength >= text.length) return text
    val matcher = GRAPHEME.matcher(text)
    var safeEnd = 0
    while (matcher.find()) {
        val end = matcher.end()
        if (end > maxLength) break
        safeEnd = end
    }
    return text.substring(0, safeEnd)
}

private fun sliceGraphemes(text: String, maxGraphemes: Int): String {
    val matcher = GRAPHEME.matcher(text)
    var count = 0
    while (matcher.find()) {
        if (count == maxGraphemes) return text.substring(0, matcher.start())
        count++
    }
    return text
}

private val GRAPHEME = Pattern.compile("\\X")
