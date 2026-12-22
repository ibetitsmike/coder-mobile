package com.coder.agents.terminal

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

// The emulator also marks bare domains and address:port as links. An address
// is a local server, which rarely has a certificate.
internal fun terminalLink(text: String): HttpUrl? = when {
    "://" in text -> text
    text.first().isDigit() && text.substringBefore('/').all { it.isDigit() || it == '.' || it == ':' } -> "http://$text"
    else -> "https://$text"
}.toHttpUrlOrNull()
