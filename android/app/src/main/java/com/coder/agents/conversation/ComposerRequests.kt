package com.coder.agents.conversation

import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

internal const val firstPendingId = 9_007_199_254_740_991L
internal fun Long.isPendingId() = this > firstPendingId - (1L shl 32)

internal data class TurnInput(
    val text: String,
    val model: String? = null,
    val effort: String? = null,
    val files: List<UploadedFile> = emptyList(),
    val skills: List<SkillInvocation> = emptyList(),
    val comments: List<LineComment> = emptyList(),
) {
    fun content(): JSONArray {
        require(text.isNotBlank() || files.isNotEmpty() || comments.isNotEmpty())
        val parts = composerParts()
        for (file in files) if (file is UploadedFile.Chat) parts.put(file.part())
        for (file in files) if (file is UploadedFile.Workspace) parts.put(file.part())
        return parts
    }

    fun fields(deferred: Boolean = false): JSONObject = JSONObject().put("content", if (deferred) JSONArray() else content())
        .put("model_config_id", model).put("reasoning_effort", effort)
}

internal sealed interface QueueChange : Submission {
    val id: Long
    data class Delete(override val id: Long) : QueueChange
    data class Promote(override val id: Long) : QueueChange
    data class Edit(override val id: Long, val editing: Boolean, val input: TurnInput? = null) : QueueChange {
        init { require(!editing || input == null) }
    }
}

internal fun JSONObject.jsonBody() = toString().toRequestBody("application/json".toMediaType())

internal fun HttpUrl.authCheck(checks: JSONObject): Request =
    Request.Builder().url(resolve("/api/v2/authcheck")!!).post(JSONObject().put("checks", checks).jsonBody()).build()

internal fun ConversationRequests.send(
    input: TurnInput,
    mcp: List<String>,
    afterTurn: Boolean = false,
    clearPlan: Boolean = false,
    steer: Boolean = false,
): Request {
    val data = input.fields().put("mcp_server_ids", JSONArray(mcp))
    if (afterTurn || steer) data.put("busy_behavior", if (afterTurn) "queue" else "steer")
    if (clearPlan) data.putPlanMode(false)
    return Request.Builder().url(chat.newBuilder().addPathSegment("messages").build()).post(data.jsonBody()).build()
}

internal fun ConversationRequests.editMessage(id: Long, input: TurnInput, mcp: List<String>): Request {
    require(id > 0 && !id.isPendingId())
    val url = chat.newBuilder().addPathSegment("messages").addPathSegment(id.toString()).build()
    val data = input.fields().put("mcp_server_ids", JSONArray(mcp))
    return Request.Builder().url(url).patch(data.jsonBody()).build()
}

internal fun ConversationRequests.command(command: ChatCommand): Request = Request.Builder()
    .url(chat.newBuilder().addPathSegment(command.trigger.drop(1)).build()).post(ByteArray(0).toRequestBody()).build()

internal fun ConversationRequests.interrupt(): Request = Request.Builder()
    .url(chat.newBuilder().addPathSegment("interrupt").build()).post(ByteArray(0).toRequestBody()).build()

internal fun ConversationRequests.archive(archived: Boolean): Request = Request.Builder().url(chat)
    .patch(JSONObject().put("archived", archived).jsonBody()).build()

internal fun ConversationRequests.plan(enabled: Boolean): Request = Request.Builder().url(chat)
    .patch(JSONObject().putPlanMode(enabled).jsonBody()).build()

internal fun ConversationRequests.queue(change: QueueChange): Request {
    require(change.id > 0 && !change.id.isPendingId())
    val url = chat.newBuilder().addPathSegment("queue").addPathSegment(change.id.toString())
    val request = Request.Builder()
    return when (change) {
        is QueueChange.Delete -> request.url(url.build()).delete()
        is QueueChange.Promote -> request.url(url.addPathSegment("promote").build()).post(ByteArray(0).toRequestBody())
        is QueueChange.Edit -> request.url(url.build()).patch(
            (change.input?.fields() ?: JSONObject()).put("editing", change.editing).jsonBody(),
        )
    }.build()
}

internal fun ConversationRequests.queuePermissions(owner: String, organization: String): Request {
    val resource = JSONObject().put("resource_type", "chat").put("owner_id", owner).put("organization_id", organization)
    val check = JSONObject().put("object", resource).put("action", "update")
    val checks = JSONObject().put("canUpdateChat", check)
    return chat.authCheck(checks)
}

internal fun HttpUrl.organization(id: String): HttpUrl.Builder {
    require(validResourceId(id))
    return resolve("/api/v2/organizations")!!.newBuilder().addPathSegment(id)
}

internal fun HttpUrl.models(id: String) = organization(id).addPathSegments("chats/models").build()
internal fun HttpUrl.mcpServers(id: String) = organization(id).addPathSegment("mcp-servers").build()
