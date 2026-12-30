package com.coder.agents.chats

import com.coder.agents.answer
import com.coder.agents.openSocket
import com.coder.agents.socketFactory
import com.coder.agents.testSession
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

class ChatSourceWaitingTest {
    private fun row(id: String, waits: Boolean? = null) = JSONObject()
        .put("id", id).put("title", id).put("status", "running")
        .put("updated_at", "2026-02-01T05:05:00Z").put("owner_id", "user")
        .apply { if (waits != null) put("fork_activity", JSONObject().put("waits_for_answer", waits)) }

    @Test fun `a list page reports every row after observing it`() = runBlocking {
        val calls = mutableListOf<String>()
        val source = DeploymentChats(testSession {
            answer(it, 200, JSONArray().put(row("one", true)).put(row("two", false)).toString())
        }, observe = { chat, _ -> calls += "observe:${chat.id}" }, waiting = { flags, live ->
            calls += "waiting:${flags.entries.joinToString { "${it.key}=${it.value}" }}:$live"
        })
        source.page(ChatQuery(), 0)
        assertEquals(listOf("observe:one", "observe:two", "waiting:one=true, two=false:false"), calls)
    }

    private fun event(chat: JSONObject) = JSONObject().put("kind", "status_change").put("chat", chat).toString()

    @Test fun `watch reports explicit flags after observing and omits missing activity fields`() = runBlocking {
        val calls = mutableListOf<String>()
        val frames = listOf(
            event(row("true", true)),
            event(row("missing")),
            event(row("empty").put("fork_activity", JSONObject())),
            event(row("false", false)),
            JSONObject().put("kind", "fork_change").put("fork_change", JSONObject().put("activity", JSONArray()
                .put(JSONObject().put("chat_id", "fork").put("activity", JSONObject().put("waits_for_answer", true)))
                .put(JSONObject().put("chat_id", "ignored").put("activity", JSONObject())))).toString(),
        )
        val source = DeploymentChats(testSession(ownThread = true) { answer(it, 200, "{}") },
            observe = { chat, _ -> calls += "observe:${chat.id}" },
            sockets = socketFactory(mapOf("/chats/watch" to { listener -> openSocket(listener, *frames.toTypedArray()) })),
            waiting = { flags, live -> calls += "waiting:${flags.entries.joinToString { "${it.key}=${it.value}" }}:$live" })
        val done = CompletableDeferred<Unit>()
        val job = launch {
            source.watch(onOpen = {}, onUpdate = { if (it.kind == "fork_change") done.complete(Unit) })
        }
        try {
            withTimeout(3_000) { done.await() }
            assertEquals(listOf(
                "observe:true", "waiting:true=true:true",
                "observe:missing", "observe:empty", "observe:false", "waiting:false=false:true",
                "waiting:fork=true:true",
            ), calls)
        } finally {
            job.cancelAndJoin()
        }
    }
}
