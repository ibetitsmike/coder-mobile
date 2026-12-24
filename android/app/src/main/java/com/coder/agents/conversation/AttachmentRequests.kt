package com.coder.agents.conversation

import com.coder.agents.auth.forUpload
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import java.io.IOException
import java.net.URLEncoder
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSink
import okio.source
import org.json.JSONException
import org.json.JSONObject

internal const val chatFileLimit = 10 * 1024 * 1024
internal const val unknownMedia = "application/octet-stream"
internal val attachmentTypes = setOf("application/json", "application/pdf", "image/gif", "image/jpeg", "image/png",
    "image/svg+xml", "image/webp", "text/csv", "text/markdown", "text/plain")
internal val String.routesToWorkspace get() = isNotEmpty() && this != unknownMedia && this !in attachmentTypes
internal val String.rasterImage get() = startsWith("image/") && this != "image/svg+xml"
internal fun imageBudget(provider: String?) =
    (if (provider?.trim()?.lowercase() in setOf("anthropic", "bedrock")) chatFileLimit / 2 else chatFileLimit) - 16 * 1024

private val unsafe = Regex("""[()\[\]{}<>'"`;,:*?|&#$\\/\s\p{Z}\p{Cc}\uFEFF_]+""")
internal fun uploadName(name: String) = name.replace(unsafe, "_").trim('_', '.').ifEmpty { "file" }

internal sealed interface UploadedFile {
    fun part(): JSONObject

    data class Chat(val id: String) : UploadedFile {
        override fun part(): JSONObject = JSONObject().put("type", "file").put("file_id", id)
    }

    data class Workspace(val path: String, val name: String, val size: Long, val media: String, val workspace: String) : UploadedFile {
        override fun part(): JSONObject = JSONObject().put("type", "workspace-file-reference")
            .put("workspace_file_path", path).put("workspace_file_name", name).put("workspace_file_size", size)
            .put("workspace_file_media_type", media).put("workspace_file_workspace_id", workspace)
    }

    companion object {
        fun decode(response: String, workspace: String? = null): UploadedFile {
            val row = JSONObject(response)
            fun required(key: String) = (row.opt(key) as? String)?.takeIf { it.isNotBlank() } ?: throw JSONException(key)
            if (workspace == null) return Chat(required("id").takeIf(::validResourceId) ?: throw JSONException("id"))
            if (required("workspace_id") != workspace) throw JSONException("workspace_id")
            val size = row.getLong("size").takeIf { it >= 0 } ?: throw JSONException("size")
            return Workspace(required("path"), required("name"), size, row.optional("media_type").orEmpty().ifBlank { unknownMedia }, workspace)
        }
    }
}

private fun HttpUrl.upload(name: String, body: RequestBody): Request {
    val encoded = URLEncoder.encode(uploadName(name), "UTF-8").replace("%21", "!").replace("%7E", "~")
    return Request.Builder().url(this).header("Content-Disposition", "attachment; filename=\"file\"; filename*=UTF-8''$encoded")
        .forUpload().post(body).build()
}

internal fun HttpUrl.uploadFile(organization: String, name: String, media: String, data: ByteArray): Request {
    require(validResourceId(organization) && !media.routesToWorkspace && data.size <= chatFileLimit)
    return resolve("/api/v2/chats/files")!!.newBuilder().addQueryParameter("organization", organization).build()
        .upload(name, data.toRequestBody(media.ifEmpty { unknownMedia }.toMediaType()))
}

internal fun ConversationRequests.uploadWorkspace(info: FileInfo, source: LocalFile): Request {
    val media = info.media
    require(media.routesToWorkspace)
    val type = media.toMediaType()
    val body = object : RequestBody() {
        override fun contentType() = type
        override fun writeTo(sink: BufferedSink) {
            try {
                source.open().source().use { file ->
                    var sent = 0L
                    while (true) {
                        val count = file.read(sink.buffer, 64 * 1024)
                        if (count == -1L) break
                        sink.emitCompleteSegments()
                        sent += count
                        source.sent = sent
                    }
                }
            } catch (error: RuntimeException) {
                throw IOException(error)
            }
        }
    }
    return chat.newBuilder().addPathSegment("workspace-files").build().upload(info.name, body)
}
