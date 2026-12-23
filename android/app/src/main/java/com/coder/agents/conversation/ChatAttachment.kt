package com.coder.agents.conversation

import com.coder.agents.wire.validResourceId
import java.util.Base64
import org.json.JSONObject

private val textTypes = setOf("text/plain", "text/markdown", "text/csv", "application/json")
internal val String.previewText get() = this in textTypes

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

internal data class ChatAttachment(
    val name: String?,
    val media: String,
    val id: String?,
    private val data: String? = null,
    private val dataStart: Int = 0,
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
