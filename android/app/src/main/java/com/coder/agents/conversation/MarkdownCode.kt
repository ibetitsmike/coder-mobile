package com.coder.agents.conversation

import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.IndentedCodeBlock
import org.commonmark.node.Node

internal data class MarkdownCode(val language: String, val content: String)

internal fun Node.markdownCode(): MarkdownCode? {
    val content = when (this) {
        is FencedCodeBlock -> literal.trimEnd(Char::isJsWhitespace)
        is IndentedCodeBlock -> literal.trimEnd(Char::isJsWhitespace)
        else -> return null
    }
    if (content.isEmpty()) return null
    val info = (this as? FencedCodeBlock)?.info.orEmpty().trimStart(Char::isJsWhitespace)
    val word = info.takeWhile { !it.isJsWhitespace() }
    return MarkdownCode(word.ifEmpty { "text" }, content)
}
