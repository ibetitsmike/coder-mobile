package com.coder.agents.terminal

import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.wire.webLink
import okhttp3.HttpUrl
import org.connectbot.terminal.TerminalUrl
import org.connectbot.terminal.TerminalUrlSource

// The emulator also marks bare domains and address:port as links. An address
// is a local server, which rarely has a certificate.
internal fun terminalLink(text: String, forward: PortForwardHost? = null): HttpUrl? {
    if (text.isEmpty()) return null
    val candidate = when {
        "://" in text -> text
        text.first().isDigit() && text.substringBefore('/').all { it.isDigit() || it == '.' || it == ':' } -> "http://$text"
        else -> "https://$text"
    }
    return candidate.webLink()?.let { forward?.rewrite(it) ?: it }
}

internal fun opensTerminalLinkDirectly(url: String, urls: List<TerminalUrl>): Boolean {
    var detected = false
    var osc8 = false
    for (link in urls) if (link.url == url) when (link.source) {
        is TerminalUrlSource.AutoDetected -> detected = true
        is TerminalUrlSource.Osc8 -> osc8 = true
    }
    return detected && !osc8
}
