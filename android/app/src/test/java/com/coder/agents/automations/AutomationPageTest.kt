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
        var getFailure: Exception? = null
        var listFailure: Exception? = null
        var getMissing = false
        var listMissing = false
        var getGate: CompletableDeferred<Unit>? = null

        suspend fun send(request: Request): String {
            val path = request.url.encodedPath
            if (path == "/api/v2/authcheck") return "{}"
            if (path == getPath) {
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
}
