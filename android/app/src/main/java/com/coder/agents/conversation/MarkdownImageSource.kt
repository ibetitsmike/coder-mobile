package com.coder.agents.conversation

import okhttp3.HttpUrl
import okhttp3.Request

internal data class RemoteImageSource(val url: HttpUrl, val external: Boolean) {
    fun request(consented: Boolean): Request? {
        if (external && !consented) return null
        return Request.Builder().url(url).build()
    }
}

internal fun remoteImageSource(source: String, origin: HttpUrl, forward: PortForwardHost? = null): RemoteImageSource? {
    if (source.startsWith("data:", ignoreCase = true)) return null
    if ('\\' in source || source.any(Char::isISOControl)) return null
    val trimmed = source.trim(Char::isJsWhitespace)
    if (trimmed.isEmpty()) return null
    val resolved = origin.resolve(trimmed) ?: return null
    if (resolved.username.isNotEmpty() || resolved.password.isNotEmpty()) return null
    val absolute = trimmed.startsWith("https://", true) || trimmed.startsWith("http://", true)
    val url = if (forward != null && absolute) forward.rewrite(resolved) ?: return null else resolved
    if (!url.isHttps || url.scheme != origin.scheme) return null
    val external = url.host != origin.host || url.port != origin.port
    return RemoteImageSource(url, external)
}

private const val thumbnailUrlLimit = 4096

internal fun thumbnailSource(source: String?, origin: HttpUrl): RemoteImageSource? {
    if (source == null || source.length > thumbnailUrlLimit) return null
    return remoteImageSource(source, origin)?.takeIf { it.url.toString().length <= thumbnailUrlLimit }
}

private val inlineHeaders = attachmentTypes.filter { it.rasterImage }.associateBy { "data:$it;base64," }

internal fun inlineMarkdownImage(source: String): ChatAttachment? {
    val (header, media) = inlineHeaders.entries.firstOrNull { source.startsWith(it.key, ignoreCase = true) } ?: return null
    if (source.length - header.length !in 1..inlineEncodedLimit) return null
    // Keep the original string until the image is visible and decoding runs off the UI thread.
    return ChatAttachment(null, media, null, source, dataStart = header.length)
}
