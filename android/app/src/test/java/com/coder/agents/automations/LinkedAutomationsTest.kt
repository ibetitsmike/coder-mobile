package com.coder.agents.automations

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.ui.linkedAutomationsVisible
import com.coder.agents.wire.Organization
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class LinkedAutomationsTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val path = "/api/experimental/organizations/org/chats/automations"

    private fun row(id: String, target: String? = null) = JSONObject()
        .put("id", id).put("organization_id", "org").put("owner_id", "owner")
        .put("name", id).put("kind", "schedule")
        .put("target_mode", if (target == null) "new_chat" else "existing_chat")
        .put("target_chat_id", target)
        .put("target_chat", target?.let {
            JSONObject().put("id", it).put("title", "Chat").put("archived", false)
        })

    private fun rows(vararg rows: JSONObject) = JSONArray().apply { rows.forEach(::put) }.toString()

    private fun chat(id: String = "chat", organization: String? = "org", automation: String? = null) =
        ChatSummary(id, "Chat", ChatStatus.Waiting, Instant.EPOCH,
            organizationId = organization, automationId = automation)

    private fun feed(
        offered: () -> Boolean = { true },
        online: () -> Boolean = { true },
        demo: Boolean = false,
        send: suspend (Request) -> String,
    ) = LinkedAutomations(origin, send, offered, online, demo)

    @Test fun `linked rows keep server order and include a creator only once`() = runTest {
        val requests = mutableListOf<Request>()
        val linked = feed { request ->
            requests += request
            rows(
                row("other", "another"),
                row("target", "chat"),
                row("creator", "chat"),
                row("unrelated", "another"),
            )
        }
        linked.load(chat(automation = "creator"))
        assertEquals(listOf("target", "creator"), linked.rows?.map { it.id })
        assertEquals(1, requests.size)
        assertEquals(path, requests.single().url.encodedPath)
        assertNull(requests.single().url.query)
        assertFalse(linked.failed)
        assertFalse(linked.loading)

        linked.load(chat(automation = "creator"))
        assertEquals(2, requests.size)
    }

    @Test fun `a creator with another target is linked too`() = runTest {
        val linked = feed { rows(row("creator"), row("target", "chat")) }
        linked.load(chat(automation = "creator"))
        assertEquals(listOf("creator", "target"), linked.rows?.map { it.id })
    }

    @Test fun `missing organization, capability, connectivity and demo do not ask`() = runTest {
        var requests = 0
        var offered = true
        var online = true
        val linked = feed(offered = { offered }, online = { online }) {
            requests++
            rows()
        }
        linked.load(chat(organization = null))
        offered = false
        linked.load(chat())
        offered = true
        online = false
        linked.load(chat())
        online = true
        val demoLinked = feed(demo = true) {
            requests++
            rows()
        }
        demoLinked.load(chat())
        assertEquals(0, requests)
        assertNull(linked.rows)
        assertFalse(linked.failed)
        assertFalse(linked.loading)
    }

    @Test fun `a failure keeps previous rows and an initial failure has no rows`() = runTest {
        var failure: Exception? = IOException("offline")
        val linked = feed {
            failure?.let { throw it }
            rows(row("target", "chat"))
        }
        linked.load(chat())
        assertNull(linked.rows)
        assertTrue(linked.failed)
        assertFalse(linked.loading)

        failure = null
        linked.load(chat())
        assertEquals(listOf("target"), linked.rows?.map { it.id })
        assertFalse(linked.failed)

        failure = IOException("offline")
        linked.load(chat())
        assertEquals(listOf("target"), linked.rows?.map { it.id })
        assertTrue(linked.failed)
        assertFalse(linked.loading)
    }

    @Test fun `404 means no linked automations`() = runTest {
        var missing = false
        val linked = feed {
            if (missing) throw HttpFailure(404)
            rows(row("target", "chat"))
        }
        linked.load(chat())
        assertEquals(listOf("target"), linked.rows?.map { it.id })
        missing = true
        linked.load(chat())
        assertEquals(emptyList<Automation>(), linked.rows)
        assertFalse(linked.failed)
        assertFalse(linked.loading)
    }

    @Test fun `a failed reload of empty linked automations shows the error`() = runTest {
        var calls = 0
        var failing = false
        val linked = feed {
            calls++
            if (failing) throw IOException("offline")
            if (calls == 1) rows() else rows(row("target", "chat"))
        }

        linked.load(chat())
        assertFalse(linkedAutomationsVisible(linked.rows, linked.failed))

        failing = true
        linked.load(chat())
        assertTrue(linkedAutomationsVisible(linked.rows, linked.failed))
        assertTrue(linked.failed)

        failing = false
        linked.load(chat())
        assertTrue(linkedAutomationsVisible(linked.rows, linked.failed))
        assertFalse(linked.failed)
        assertEquals(listOf("target"), linked.rows?.map { it.id })
    }

    @Test fun `a project has the automations that start their chats in it`() = runTest {
        val requests = mutableListOf<Request>()
        val linked = feed { request ->
            requests += request
            rows(row("here").put("project_id", "project"), row("elsewhere").put("project_id", "other"), row("none"),
                row("one chat", "chat").put("project_id", "project"))
        }
        linked.load(ChatProject("project", "Project", "org"))
        assertEquals(path, requests.single().url.encodedPath)
        assertEquals(listOf("here"), linked.rows?.map { it.id })
    }

    @Test fun `loading is true only while the request is running`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val linked = feed {
            gate.await()
            rows(row("target", "chat"))
        }
        val job = backgroundScope.launch { linked.load(chat()) }
        runCurrent()
        assertTrue(linked.loading)
        assertNull(linked.rows)
        gate.complete(Unit)
        job.join()
        assertFalse(linked.loading)
        assertEquals(listOf("target"), linked.rows?.map { it.id })
    }

    @Test fun `an offline reload keeps rows without another request`() = runTest {
        var online = true
        var requests = 0
        val linked = feed(online = { online }) {
            requests++
            rows(row("target", "chat"))
        }
        linked.load(chat())
        online = false
        linked.load(chat())
        assertEquals(1, requests)
        assertEquals(listOf("target"), linked.rows?.map { it.id })
        assertFalse(linked.failed)
        assertFalse(linked.loading)
    }

    @Test fun `linked loading does not change the shared automation feed`() = runTest {
        val sharedRequests = mutableListOf<Request>()
        val shared = AutomationFeed(origin, send = { request ->
            sharedRequests += request
            if (request.url.encodedPath == "/api/v2/authcheck") "{}" else rows(row("shared", "chat"))
        }, organizations = { listOf(Organization("org", "Org", false)) })
        shared.filter = AutomationFilter(search = "shared")
        shared.refresh()
        val filter = shared.filter
        val sharedRows = shared.rows
        val requestCount = sharedRequests.size

        val linked = feed { rows(row("linked", "chat")) }
        linked.load(chat())

        assertEquals(filter, shared.filter)
        assertEquals(sharedRows, shared.rows)
        assertEquals(requestCount, sharedRequests.size)
    }

    @Test fun `an answer for another chat is discarded`() = runTest {
        val firstGate = CompletableDeferred<Unit>()
        var calls = 0
        val linked = feed {
            calls++
            if (calls == 1) {
                firstGate.await()
                rows(row("old", "first"))
            } else {
                rows(row("new", "second"))
            }
        }
        val first = backgroundScope.launch { linked.load(chat("first")) }
        runCurrent()
        val second = backgroundScope.launch { linked.load(chat("second")) }
        runCurrent()
        assertNull(linked.rows)
        firstGate.complete(Unit)
        first.join()
        second.join()
        runCurrent()
        assertEquals(listOf("new"), linked.rows?.map { it.id })
        assertFalse(linked.failed)
        assertFalse(linked.loading)
        assertEquals(2, calls)
    }
}
