package com.coder.agents.ui

import androidx.compose.runtime.compositionLocalOf
import com.coder.agents.conversation.RemoteImageSource
import okhttp3.HttpUrl

// One reader approval of one external image in one durable message, held only for this visit.
internal data class MarkdownImageConsent(val messageId: Long, val source: String, val origin: HttpUrl, val url: HttpUrl)

internal fun imageConsent(message: Long?, source: String, origin: HttpUrl?, remote: RemoteImageSource?): MarkdownImageConsent? {
    if (message == null || origin == null || remote?.external != true) return null
    return MarkdownImageConsent(message, source, origin, remote.url)
}

internal val LocalImageConsent = compositionLocalOf<MutableSet<MarkdownImageConsent>?> { null }
internal val LocalTranscriptMessage = compositionLocalOf<Long?> { null }
