package com.coder.agents.conversation

import com.coder.agents.chats.webLink
import okhttp3.HttpUrl
import org.nibor.autolink.LinkExtractor
import org.nibor.autolink.LinkType

internal data class BareLink(val start: Int, val end: Int, val url: HttpUrl)

// Recognize email spans too, to avoid linking just the host in user@www.example.org.
private val bareLinkExtractor = LinkExtractor.builder().build()

internal fun bareLinks(text: String): List<BareLink> {
    if (!text.contains(':') && !text.contains('.')) return emptyList()
    val links = mutableListOf<BareLink>()
    // autolink-java expects lowercase www. Normalize only that prefix to keep UTF-16 offsets intact.
    val scan = if ('W' in text) text.replace("www.", "www.", ignoreCase = true) else text
    for (span in bareLinkExtractor.extractLinks(scan)) {
        if (span.type == LinkType.EMAIL) continue
        // A partially received Markdown destination is not a separate bare URL.
        var left = span.beginIndex
        while (left > 0 && text[left - 1].isWhitespace()) left--
        if (left >= 2 && text.startsWith("](", left - 2)) continue
        var end = span.endIndex
        while (end > span.beginIndex && text[end - 1] in "_~*") end--
        val raw = text.substring(span.beginIndex, end)
        val candidate = if (span.type == LinkType.WWW) "http://$raw" else raw
        val url = candidate.webLink() ?: continue
        if (underscoreInFinalHostLabels(url.host)) continue
        links.add(BareLink(span.beginIndex, end, url))
    }
    return links
}

private fun underscoreInFinalHostLabels(host: String): Boolean {
    val underscore = host.lastIndexOf('_')
    if (underscore < 0) return false
    // GFM disallows underscores in the final two labels, ignoring the DNS root dot.
    val lastDot = host.lastIndexOf('.', host.length - 2)
    return underscore > host.lastIndexOf('.', lastDot - 1)
}
