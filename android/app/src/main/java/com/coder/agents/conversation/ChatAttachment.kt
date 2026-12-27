package com.coder.agents.conversation

import com.coder.agents.wire.validResourceId
import java.io.OutputStream
import java.util.Base64
import org.json.JSONObject

private val textTypes = setOf("text/plain", "text/markdown", "text/csv", "application/json")
internal val String.previewText get() = this in textTypes
internal val String.pdf get() = this == "application/pdf"
internal val String.video get() = startsWith("video/")

// What the app can show. The web only downloads PDFs and videos.
internal val String.viewable get() = rasterImage || previewText || pdf || video

private val spaces = Regex("\\s+")

// formatTextAttachmentPreview (fetchTextAttachment.ts:16-25).
internal fun textSnippet(text: String, length: Int = 150): String {
    val line = text.take(length * 4).replace(spaces, " ").trim()
    return line.substring(0, line.offsetByCodePoints(0, minOf(length, line.codePointCount(0, line.length))))
}

// Parts of a long text for a lazy list, split after a line where one ends in time.
internal fun textRanges(text: String, limit: Int = 4096): List<IntRange> = buildList {
    var start = 0
    while (start < text.length) {
        if (text.length - start <= limit) {
            add(start until text.length)
            break
        }
        val line = text.lastIndexOf('\n', start + limit - 1)
        if (line > start) {
            add(start until line)
            start = line + 1
        } else {
            val end = start + limit - if (text[start + limit].isLowSurrogate()) 1 else 0
            add(start until end)
            start = end
        }
    }
}

internal fun textParts(text: String, limit: Int = 4096): List<String> =
    textRanges(text, limit).map { text.substring(it) }

private val extensions = mapOf(
    "application/json" to "json", unknownMedia to "bin", "application/pdf" to "pdf",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation" to "pptx",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" to "xlsx",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document" to "docx",
    "application/x-tar" to "tar", "application/xml" to "xml", "image/jpeg" to "jpg", "image/svg+xml" to "svg",
    "text/csv" to "csv", "text/markdown" to "md", "text/plain" to "txt",
)
private val imageExtension = Regex("image/([a-zA-Z0-9]{1,8})")
private val unsafeName = Regex("[\\p{Cc}\\p{Cf}]")
private val unsafeExtension = Regex("[^a-zA-Z0-9]")

internal const val inlineEncodedLimit = (chatFileLimit + 2) / 3 * 4

/** Where the bytes of a chat's files come from. */
internal interface ChatFiles {
    suspend fun download(file: ChatAttachment): ByteArray
    suspend fun recording(id: String, target: OutputStream)
}

internal data class ChatAttachment(
    val name: String?,
    val media: String,
    val id: String?,
    private val data: String? = null,
    private val dataStart: Int = 0,
    /** Names the preview of a file without an [id]. */
    val cacheKey: String? = id,
) {
    private val suggested = name?.substringAfterLast('/')?.substringAfterLast('\\')?.replace(unsafeName, "")
        ?.trim()?.take(200)?.takeUnless { it.isBlank() || it == "." || it == ".." }
    private val suffix = suggested?.takeIf { it.lastIndexOf('.') > 0 }?.substringAfterLast('.')?.ifEmpty { null }
    private val mediaExtension = extensions[media] ?: imageExtension.matchEntire(media)?.groupValues?.get(1)?.lowercase()
    private val extension = extensions[media] ?: (suffix ?: mediaExtension ?: media.substringAfter('/', ""))
        .replace(unsafeExtension, "").take(4).lowercase()
    val badge = extension.uppercase()
    val downloadName = when {
        suggested == null -> if (extension.isEmpty()) "attachment" else "attachment.$extension"
        suggested.startsWith('.') || suffix != null || media == unknownMedia || mediaExtension == null -> suggested
        else -> "$suggested.$mediaExtension"
    }

    suspend fun bytes(fetch: suspend (String) -> ByteArray): ByteArray {
        if (id != null) {
            require(validResourceId(id))
            return fetch(id)
        }
        require(data != null && dataStart in 0..data.length && data.length - dataStart <= inlineEncodedLimit)
        return Base64.getDecoder().decode(data.substring(dataStart)).also { require(it.size <= chatFileLimit) }
    }

    companion object {
        fun decode(part: JSONObject): ChatAttachment? {
            val id = (part.opt("file_id") as? String)?.ifEmpty { null }
            val data = if (id == null) (part.opt("data") as? String)?.ifEmpty { null } else null
            if (id == null && data == null) return null
            val media = (part.opt("media_type") as? String)?.substringBefore(';')?.trim()?.lowercase()
            return ChatAttachment(part.attachmentName(), media?.ifEmpty { null } ?: unknownMedia, id, data)
        }
    }
}
