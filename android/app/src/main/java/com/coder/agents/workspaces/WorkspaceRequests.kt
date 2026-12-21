package com.coder.agents.workspaces

import com.coder.agents.conversation.NewChatRequests
import com.coder.agents.conversation.optionalRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

private const val workspacePageSize = 25
private const val maxWorkspaceChatIds = 25

internal class WorkspaceRequests(private val origin: HttpUrl) {
    fun page(query: String, offset: Int): HttpUrl {
        require(offset >= 0)
        val url = origin.resolve("/api/v2/workspaces")!!.newBuilder()
        if (query.isNotEmpty()) url.addQueryParameter("q", query)
        return url.addQueryParameter("limit", workspacePageSize.toString())
            .addQueryParameter("offset", offset.toString()).build()
    }

    fun chats(ids: List<String>): HttpUrl {
        require(ids.size in 1..maxWorkspaceChatIds && ids.all(::validWorkspaceId))
        return origin.resolve("/api/v2/chats/by-workspace")!!.newBuilder()
            .addQueryParameter("workspace_ids", ids.joinToString(",")).build()
    }

    fun feed(query: WorkspaceQuery, send: suspend (Request) -> String) = WorkspaceFeed(
        links = { ids -> links(ids, send) },
        fetch = { offset ->
            withContext(Dispatchers.Default) {
                decodeWorkspacePage(send(Request.Builder().url(page(query.value, offset)).build()))
            }
        },
    )

    suspend fun links(ids: List<String>, send: suspend (Request) -> String): Map<String, String>? =
        withContext(Dispatchers.Default) {
            if (ids.isEmpty()) return@withContext emptyMap()
            val allowed = optionalRequest { JSONObject(send(NewChatRequests(origin).permissions())).opt("createChat") }
            if (allowed != true) return@withContext null
            buildMap {
                for (batch in ids.chunked(maxWorkspaceChatIds)) {
                    val links = optionalRequest {
                        val request = Request.Builder().url(chats(batch)).build()
                        decodeWorkspaceChats(send(request), batch)
                    }
                    if (links != null) putAll(links)
                }
            }
        }
}

internal fun decodeWorkspaceChats(body: String, ids: List<String>): Map<String, String> {
    val links = JSONObject(body)
    return buildMap {
        for (id in ids) {
            val chat = links.opt(id) as? String ?: continue
            if (validWorkspaceId(id) && validWorkspaceId(chat)) put(id, chat)
        }
    }
}
