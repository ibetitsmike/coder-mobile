package com.coder.agents.conversation

import com.coder.agents.wire.countInvisibleCharacters
import com.coder.agents.wire.webLink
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

// File and code endings are deliberately absent from this list of website endings.
private val usualTopLevelDomains = setOf(
    "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "dev", "app", "io", "ai", "co", "me",
    "tv", "cloud", "online", "site", "page", "tech", "xyz", "shop", "store", "blog", "link", "live", "space",
    "website", "email", "top", "club", "pro", "de", "uk", "us", "ca", "fr", "nl", "eu", "ch", "be", "es",
    "it", "se", "dk", "fi", "cz", "pt", "jp", "cn", "kr", "au", "nz", "br", "ru", "ie", "ly", "fm", "gg",
)

private val labelEdgePunctuation = ".,;:!?()[]{}<>\"'‘’“”"
private val webAddress = Regex("https?://", RegexOption.IGNORE_CASE)

private fun sameHost(left: String, right: String): Boolean {
    fun withoutWww(value: String) = if (value.startsWith("www.", ignoreCase = true)) value.substring(4) else value
    return withoutWww(left).equals(withoutWww(right), ignoreCase = true)
}

private fun bareDomainUrl(label: String, known: Set<String>): HttpUrl? {
    val end = label.indexOfFirst { it in "/?#:" }.let { if (it < 0) label.length else it }
    val host = label.substring(0, end)
    val labels = host.split('.')
    if (labels.size < 2 || labels.any { part ->
            part.isEmpty() || part.any { !it.isLetterOrDigit() && it != '-' }
        }
    ) return null
    val url = "https://$label".webLink() ?: return null
    if (known.any { sameHost(url.host, it) }) return url
    val ending = labels.last()
    if (ending != ending.lowercase() || ending !in usualTopLevelDomains) return null
    return url
}

internal fun misleadingLabel(label: String, destination: HttpUrl, known: Set<String> = emptySet()): Boolean {
    if (countInvisibleCharacters(label) > 0) return true
    // U+200C is ordinary text in some scripts but invisible in a domain.
    val addressLabel = label.replace("\u200c", "")
    val links = bareLinks(addressLabel)
    if (links.any { !sameHost(it.url.host, destination.host) }) return true
    if (links.isEmpty() && webAddress.containsMatchIn(addressLabel)) return true
    val bare = bareDomainUrl(addressLabel.trim { it.isWhitespace() || it in labelEdgePunctuation }, known) ?: return false
    return !sameHost(bare.host, destination.host)
}

private fun underscoreInFinalHostLabels(host: String): Boolean {
    val underscore = host.lastIndexOf('_')
    if (underscore < 0) return false
    // GFM disallows underscores in the final two labels, ignoring the DNS root dot.
    val lastDot = host.lastIndexOf('.', host.length - 2)
    return underscore > host.lastIndexOf('.', lastDot - 1)
}
