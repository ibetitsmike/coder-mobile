package com.coder.agents.automations

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.wire.Organization
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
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
class AutomationPageTest {
    private val origin = "https://coder.example.com".toHttpUrl()
    private val ref = AutomationRef("org", "auto")
    private fun row(
        targetMode: String = "new_chat",
        model: String? = "model",
        project: String? = "project",
    ) = JSONObject()
        .put("id", "auto").put("organization_id", "org").put("owner_id", "owner")
        .put("name", "Automation").put("prompt", "Prompt").put("kind", "schedule").put("enabled", true)
        .put("target_mode", targetMode)
        .apply {
            if (model != null) put("new_chat_model_config_id", model)
            if (project != null) put("project_id", project)
            if (targetMode == "existing_chat") {
                put("target_chat_id", "chat")
                put("target_chat", JSONObject().put("id", "chat").put("title", "Chat").put("archived", false))
            }
        }

    private class Server(var row: JSONObject?) {
        private val listPath = "/api/experimental/organizations/org/chats/automations"
        private val getPath = "$listPath/auto"
        val requests = mutableListOf<Request>()
        var getCalls = 0
        var accessAnswer = "{}"
        var getFailure: Exception? = null
        var listFailure: Exception? = null
        var getMissing = false
        var listMissing = false
        var getGate: CompletableDeferred<Unit>? = null

        suspend fun send(request: Request): String {
            requests += request
            val path = request.url.encodedPath
            if (path == "/api/v2/authcheck") return accessAnswer
            if (path == getPath) {
                getCalls++
                getFailure?.let { throw it }
                getGate?.await()
                if (getMissing) throw HttpFailure(404)
                return row?.toString() ?: throw HttpFailure(404)
            }
            if (path == listPath) {
                listFailure?.let { throw it }
                if (listMissing) throw HttpFailure(404)
                return row?.let { JSONArray().put(it).toString() } ?: "[]"
            }
            error(path)
        }
    }

    private fun catalog(vararg models: Pair<String, String>) = ModelCatalog(
        options = models.map { (id, label) ->
            ChatModel(id, label, "provider", "Provider", emptyList(), null)
        },
        defaultId = null, needsKey = false,
    )

    private suspend fun loadedPage(
        server: Server,
        models: suspend (String) -> ModelCatalog = { catalog() },
        projects: suspend () -> List<ChatProject> = { emptyList() },
    ): AutomationPage {
        val feed = AutomationFeed(origin, send = server::send,
            organizations = { listOf(Organization("org", "Organization", true)) })
        feed.refresh()
        return AutomationPage(ref, feed, models, projects)
    }

    @Test fun `feed replacements and removals update the page without a request`() = runTest {
        val server = Server(row())
        val feed = AutomationFeed(origin, send = server::send,
            organizations = { listOf(Organization("org", "Organization", true)) })
        feed.refresh()
        val page = AutomationPage(ref, feed, models = { catalog() }, projects = { emptyList() })
        val before = server.requests.size
        val changed = requireNotNull(page.automation).copy(name = "Changed", enabled = false)
        feed.replace(changed)
        assertEquals(changed, page.automation)
        assertEquals(before, server.requests.size)
        feed.remove(ref)
        assertNull(page.automation)
        assertTrue(page.gone)
        assertEquals(before, server.requests.size)
    }

    @Test fun `pause and resume answers update the page without a confirmation read`() = runTest {
        val original = requireNotNull(decodeAutomation(row().put("enabled", true)))
        val answers = mutableListOf(
            row().put("enabled", false).toString(),
            row().put("enabled", true).toString(),
        )
        val requests = mutableListOf<Request>()
        val send: suspend (Request) -> String = { request ->
            requests += request
            assertEquals("PATCH", request.method)
            answers.removeAt(0)
        }
        val feed = AutomationFeed(origin, send = send, organizations = { emptyList() })
        val page = AutomationPage(ref, feed, models = { catalog() }, projects = { emptyList() })
        feed.replace(original)
        val acts = AutomationActs(feed, send, backgroundScope)
        acts.start(original, Act.Pause)
        runCurrent()
        assertFalse(requireNotNull(page.automation).enabled)
        acts.start(requireNotNull(page.automation), Act.Resume)
        runCurrent()
        assertTrue(requireNotNull(page.automation).enabled)
        assertEquals(listOf("PATCH", "PATCH"), requests.map { it.method })
        assertTrue(answers.isEmpty())
    }

    @Test fun `page starts with the feed row`() = runTest {
        val page = loadedPage(Server(row()))
        assertEquals("auto", page.automation?.id)
        assertNull(page.failure)
    }

    @Test fun `a failure keeps the automation and a success clears it`() = runTest {
        val server = Server(row())
        val page = loadedPage(server)
        val before = page.automation
        server.getFailure = IOException("offline")
        page.retry()
        assertEquals(before, page.automation)
        assertTrue(page.failure is IOException)
        server.getFailure = null
        page.retry()
        assertNull(page.failure)
    }

    @Test fun `deleted stops the polling`() = runTest {
        val server = Server(row())
        val page = loadedPage(server)
        server.getMissing = true
        server.row = null
        val polling = backgroundScope.launch { page.poll() }
        runCurrent()
        assertTrue(page.gone)
        assertFalse(page.unavailable)
        assertTrue(polling.isCompleted)
    }

    @Test fun `unavailable is shown without marking the automation deleted`() = runTest {
        val server = Server(row())
        val page = loadedPage(server)
        server.getMissing = true
        server.listMissing = true
        val polling = backgroundScope.launch { page.poll() }
        runCurrent()
        assertTrue(page.unavailable)
        assertFalse(page.gone)
        polling.cancelAndJoin()
    }

    @Test fun `model and project names are asked for only once`() = runTest {
        var modelCalls = 0
        var projectCalls = 0
        val page = loadedPage(Server(row()), models = {
            modelCalls++
            catalog("model" to "Model")
        }, projects = {
            projectCalls++
            listOf(ChatProject("project", "Project"))
        })
        page.retry()
        page.retry()
        assertEquals(Named.Name("Model"), page.model)
        assertEquals(Named.Name("Project"), page.project)
        assertEquals(1, modelCalls)
        assertEquals(1, projectCalls)
    }

    @Test fun `a model absent from the catalog is missing`() = runTest {
        val page = loadedPage(Server(row(model = "missing")), models = {
            catalog("model" to "Model")
        })
        page.retry()
        assertEquals(Named.Missing, page.model)
    }

    @Test fun `an existing chat target does not request names`() = runTest {
        var modelCalls = 0
        var projectCalls = 0
        val page = loadedPage(Server(row(targetMode = "existing_chat")), models = {
            modelCalls++
            catalog()
        }, projects = {
            projectCalls++
            emptyList()
        })
        page.retry()
        assertEquals(0, modelCalls)
        assertEquals(0, projectCalls)
    }

    @Test fun `a failed model lookup retries without asking for the project again`() = runTest {
        var modelCalls = 0
        var projectCalls = 0
        val page = loadedPage(Server(row()), models = {
            modelCalls++
            if (modelCalls == 1) throw IOException("models offline")
            catalog("model" to "Model")
        }, projects = {
            projectCalls++
            listOf(ChatProject("project", "Project"))
        })
        page.retry()
        assertNull(page.model)
        assertEquals(Named.Name("Project"), page.project)
        assertEquals(1, modelCalls)
        assertEquals(1, projectCalls)
        page.retry()
        assertEquals(Named.Name("Model"), page.model)
        assertEquals(2, modelCalls)
        assertEquals(1, projectCalls)
    }

    @Test fun `a new target model asks for its name again`() = runTest {
        var modelCalls = 0
        val server = Server(row())
        val page = loadedPage(server, models = {
            modelCalls++
            catalog("model" to "Model", "other" to "Other")
        }, projects = {
            listOf(ChatProject("project", "Project"))
        })
        page.retry()
        assertEquals(Named.Name("Model"), page.model)
        server.row = row(model = "other")
        page.retry()
        assertEquals(Named.Name("Other"), page.model)
        assertEquals(2, modelCalls)
    }

    @Test fun `canceling a poll leaves the last state and failure unchanged`() = runTest {
        val server = Server(row())
        val page = loadedPage(server)
        val before = page.automation
        server.getGate = CompletableDeferred()
        val polling = backgroundScope.launch { page.poll() }
        runCurrent()
        polling.cancelAndJoin()
        assertEquals(before, page.automation)
        assertNull(page.failure)
    }

    @Test fun `page asks access after a restart without a list`() = runTest {
        val server = Server(row())
        server.accessAnswer = JSONObject()
            .put("owner:org:run", true)
            .put("owner:org:update", true)
            .put("owner:org:delete", true)
            .toString()
        val feed = AutomationFeed(origin, send = server::send, organizations = { emptyList() })
        val page = AutomationPage(ref, feed, models = { catalog() }, projects = { emptyList() })
        page.retry()
        assertEquals(AutomationAccess(true, true, true), page.access)
        assertEquals(
            listOf("/api/experimental/organizations/org/chats/automations/auto", "/api/v2/authcheck"),
            server.requests.map { it.url.encodedPath },
        )
        page.retry()
        assertEquals(1, server.requests.count { it.url.encodedPath == "/api/v2/authcheck" })
    }

    @Test fun `page retries a find when an action changes its organization`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val requests = mutableListOf<Request>()
        var getCalls = 0
        val getPath = "/api/experimental/organizations/org/chats/automations/auto"
        val send: suspend (Request) -> String = { request ->
            requests += request
            when (request.url.encodedPath) {
                "/api/v2/authcheck" -> "{}"
                getPath -> {
                    getCalls++
                    if (getCalls == 1) {
                        val stale = row().put("name", "stale").toString()
                        gate.await()
                        stale
                    } else row().put("name", "fresh").toString()
                }
                else -> error(request.url.toString())
            }
        }
        val feed = AutomationFeed(origin, send = send, organizations = { emptyList() })
        val page = AutomationPage(ref, feed, models = { catalog() }, projects = { emptyList() })
        val retry = backgroundScope.launch { page.retry() }
        runCurrent()
        feed.replace(requireNotNull(decodeAutomation(row().put("name", "stale"))))
        gate.complete(Unit)
        retry.join()
        assertEquals(2, getCalls)
        assertEquals("fresh", page.automation?.name)
        assertEquals(listOf(getPath, getPath, "/api/v2/authcheck"), requests.map { it.url.encodedPath })
    }

    @Test fun `retry waits for a running round and asks once more`() = runTest {
        val server = Server(row())
        val page = loadedPage(server)
        val gate = CompletableDeferred<Unit>()
        server.getGate = gate
        val first = backgroundScope.launch { page.retry() }
        runCurrent()
        val second = backgroundScope.launch { page.retry() }
        runCurrent()
        assertEquals(1, server.getCalls)
        server.getGate = null
        gate.complete(Unit)
        first.join()
        second.join()
        runCurrent()
        assertEquals(2, server.getCalls)
    }

}
