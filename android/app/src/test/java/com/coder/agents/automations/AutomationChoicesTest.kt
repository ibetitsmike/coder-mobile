package com.coder.agents.automations

import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.ownRootChats
import com.coder.agents.chats.pageLimit
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.wire.Organization
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AutomationChoicesTest {
    private val origin = "https://coder.example.com".toHttpUrl()

    private fun chat(
        id: String,
        owner: String = "viewer",
        organization: String = "org",
        parent: String? = null,
        archived: Boolean = false,
    ) = ChatSummary(
        id = id,
        title = id,
        status = ChatStatus.Waiting,
        updatedAt = Instant.EPOCH,
        ownerId = owner,
        organizationId = organization,
        parentId = parent,
        archived = archived,
    )

    private fun catalog(vararg ids: String) = ModelCatalog(
        options = ids.map { ChatModel(it, it, "provider", "Provider", emptyList(), null) },
        defaultId = null,
        needsKey = false,
    )

    private fun choices(
        canCreate: suspend () -> List<Organization> = { emptyList() },
        models: suspend (String) -> ModelCatalog = { catalog() },
        projects: suspend () -> List<ChatProject> = { emptyList() },
        chats: suspend (String, Int, String) -> ChatPage = { _, _, _ -> ChatPage(emptyList(), 0) },
    ) = AutomationChoices("viewer", canCreate, models, projects, chats)

    @Test fun `own root chat URL keeps filters offset and search quotes`() {
        val plain = origin.ownRootChats(100, "")
        assertEquals("/api/v2/chats", plain.encodedPath)
        assertEquals("50", plain.queryParameter("limit"))
        assertEquals("100", plain.queryParameter("offset"))
        assertEquals("archived:false source:created_by_me", plain.queryParameter("q"))

        val searched = origin.ownRootChats(-1, "  quoted \"phrase\"  ")
        assertEquals("0", searched.queryParameter("offset"))
        assertEquals("archived:false source:created_by_me search:\"quoted phrase\"",
            searched.queryParameter("q"))
        assertEquals("archived:false source:created_by_me search:\" \"",
            origin.ownRootChats(0, "\"\"").queryParameter("q"))
    }

    @Test fun `organizations use create permission and expose failure`() = runTest {
        val allowed = listOf(Organization("org", "Organization", true))
        var calls = 0
        val choices = choices(canCreate = {
            calls++
            allowed
        })
        assertTrue(choices.organizations is Choices.Loading)
        choices.loadOrganizations()
        assertEquals(Choices.Loaded(allowed), choices.organizations)
        assertEquals(1, calls)

        val denied = choices(canCreate = { emptyList() })
        denied.loadOrganizations()
        assertEquals(Choices.Loaded<Organization>(emptyList()), denied.organizations)

        val failure = IOException("offline")
        val failed = choices(canCreate = { throw failure })
        failed.loadOrganizations()
        assertSame(failure, (failed.organizations as Choices.Failed).error)
    }

    @Test fun `target choices follow the organization and discard an old answer`() = runTest {
        val oldAnswer = CompletableDeferred<ModelCatalog>()
        val choices = choices(models = { organization ->
            if (organization == "old") oldAnswer.await() else catalog("new")
        }, projects = {
            listOf(
                ChatProject("one", "One", "old"),
                ChatProject("two", "Two", "new"),
                ChatProject("three", "Three", "other"),
            )
        })
        val old = backgroundScope.launch { choices.loadTarget("old") }
        runCurrent()
        choices.loadTarget("new")
        assertEquals(Choices.Loaded(catalog("new").options), choices.models)
        assertEquals(Choices.Loaded(listOf(ChatProject("two", "Two", "new"))), choices.projects)

        oldAnswer.complete(catalog("old"))
        old.join()
        assertEquals(Choices.Loaded(catalog("new").options), choices.models)
        assertEquals(Choices.Loaded(listOf(ChatProject("two", "Two", "new"))), choices.projects)
    }

    @Test fun `another organization drops every loaded target before anything loads`() = runTest {
        val answer = CompletableDeferred<Unit>()
        var pages = 0
        val choices = choices(models = { catalog("model") }, projects = { listOf(ChatProject("one", "One", "org")) },
            chats = { _, _, _ ->
                if (pages++ > 0) answer.await()
                ChatPage(listOf(chat("chat$pages")), pageLimit)
            })
        choices.loadTarget("org")
        choices.loadChats("org", "")
        assertTrue(choices.chats is Choices.Loaded)
        val more = backgroundScope.launch { choices.loadMoreChats() }
        runCurrent()

        choices.selectOrganization("other")
        assertEquals(listOf(Choices.Loading, Choices.Loading, Choices.Loading),
            listOf(choices.models, choices.projects, choices.chats))
        assertFalse(choices.moreChats || choices.loadingMore)
        answer.complete(Unit)
        more.join()
        assertEquals(Choices.Loading, choices.chats)
    }

    @Test fun `one target failure does not hide the other choice`() = runTest {
        val failure = IOException("models offline")
        val project = ChatProject("project", "Project", "org")
        val choices = choices(models = { throw failure }, projects = { listOf(project) })
        choices.loadTarget("org")
        assertSame(failure, (choices.models as Choices.Failed).error)
        assertEquals(Choices.Loaded(listOf(project)), choices.projects)
    }

    @Test fun `target choices publish models and projects independently`() = runTest {
        val modelAnswer = CompletableDeferred<ModelCatalog>()
        val projectAnswer = CompletableDeferred<List<ChatProject>>()
        val choices = choices(models = { modelAnswer.await() }, projects = { projectAnswer.await() })
        val loading = backgroundScope.launch { choices.loadTarget("org") }
        runCurrent()
        val project = ChatProject("project", "Project", "org")
        projectAnswer.complete(listOf(project))
        runCurrent()
        assertEquals(Choices.Loaded(listOf(project)), choices.projects)
        assertTrue(choices.models is Choices.Loading)

        modelAnswer.complete(catalog("model"))
        loading.join()
        assertEquals(Choices.Loaded(catalog("model").options), choices.models)
        assertEquals(Choices.Loaded(listOf(project)), choices.projects)
    }

    @Test fun `chat choices keep only own active roots and remove duplicates`() = runTest {
        val first = chat("first")
        val second = chat("second")
        val offsets = mutableListOf<Int>()
        val choices = choices(chats = { _, offset, _ ->
            offsets += offset
            if (offset == 0) ChatPage(listOf(
                first,
                first.copy(title = "duplicate"),
                chat("foreign-owner", owner = "other"),
                chat("foreign-organization", organization = "other"),
                chat("child", parent = "root"),
                chat("archived", archived = true),
            ), 50) else ChatPage(listOf(second), 1)
        })
        choices.loadChats("org", "")
        assertEquals(Choices.Loaded(listOf(first)), choices.chats)
        assertTrue(choices.moreChats)
        assertEquals(listOf(0), offsets)

        choices.loadMoreChats()
        assertEquals(Choices.Loaded(listOf(first, second)), choices.chats)
        assertFalse(choices.moreChats)
        assertEquals(listOf(0, 50), offsets)
    }

    @Test fun `a duplicate fitting chat still finishes the page`() = runTest {
        val first = chat("first")
        val offsets = mutableListOf<Int>()
        val choices = choices(chats = { _, offset, _ ->
            offsets += offset
            ChatPage(listOf(first, first), 50)
        })
        choices.loadChats("org", "")
        assertEquals(Choices.Loaded(listOf(first)), choices.chats)
        assertEquals(listOf(0), offsets)
        assertTrue(choices.moreChats)
    }

    @Test fun `empty full pages load at most five pages per call`() = runTest {
        val offsets = mutableListOf<Int>()
        val choices = choices(chats = { _, offset, _ ->
            offsets += offset
            if (offset == 250) ChatPage(listOf(chat("too-late")), 1)
            else ChatPage(emptyList(), 50)
        })
        choices.loadChats("org", "")
        assertEquals(listOf(0, 50, 100, 150, 200), offsets)
        assertEquals(Choices.Loaded<ChatSummary>(emptyList()), choices.chats)
        assertTrue(choices.moreChats)
    }

    @Test fun `append failure keeps chats and allows a retry`() = runTest {
        val first = chat("first")
        val second = chat("second")
        var fail = false
        val choices = choices(chats = { _, offset, _ ->
            if (offset == 50 && fail) throw IOException("offline")
            if (offset == 0) ChatPage(listOf(first), 50) else ChatPage(listOf(second), 1)
        })
        choices.loadChats("org", "")
        fail = true
        choices.loadMoreChats()
        assertEquals(Choices.Loaded(listOf(first)), choices.chats)
        assertTrue(choices.moreFailed)
        assertFalse(choices.loadingMore)
        assertTrue(choices.moreChats)

        fail = false
        choices.loadMoreChats()
        assertEquals(Choices.Loaded(listOf(first, second)), choices.chats)
        assertFalse(choices.moreFailed)
        assertFalse(choices.moreChats)
    }

    @Test fun `a late answer from an old search is ignored`() = runTest {
        val oldAnswer = CompletableDeferred<ChatPage>()
        val choices = choices(chats = { _, _, search ->
            if (search == "old") oldAnswer.await() else ChatPage(listOf(chat("new")), 1)
        })
        val old = backgroundScope.launch { choices.loadChats("org", "old") }
        runCurrent()
        choices.loadChats("org", "new")
        assertEquals(Choices.Loaded(listOf(chat("new"))), choices.chats)

        oldAnswer.complete(ChatPage(listOf(chat("old")), 1))
        old.join()
        assertEquals(Choices.Loaded(listOf(chat("new"))), choices.chats)
    }

    @Test fun `initial chat failure is exposed`() = runTest {
        val failure = IOException("offline")
        val choices = choices(chats = { _, _, _ -> throw failure })
        choices.loadChats("org", "")
        assertSame(failure, (choices.chats as Choices.Failed).error)
        assertFalse(choices.moreChats)
    }

    @Test fun `loaded and loading choices are not requested again`() = runTest {
        val requests = mutableListOf<String>()
        val modelAnswer = CompletableDeferred<ModelCatalog>()
        val choices = choices(
            canCreate = {
                requests += "organizations"
                emptyList()
            },
            models = { organization ->
                requests += "models:$organization"
                if (organization == "org") modelAnswer.await() else catalog()
            },
            projects = {
                requests += "projects"
                emptyList()
            },
        )
        choices.loadOrganizations()
        choices.loadOrganizations()
        assertEquals(listOf("organizations"), requests)

        val loading = backgroundScope.launch { choices.loadTarget("org") }
        runCurrent()
        val initialRequests = listOf("organizations", "models:org", "projects")
        assertEquals(initialRequests, requests)
        choices.loadTarget("org")
        assertEquals(initialRequests, requests)

        modelAnswer.complete(catalog("model"))
        loading.join()
        choices.loadTarget("org")
        assertEquals(initialRequests, requests)
        assertEquals(Choices.Loaded(catalog("model").options), choices.models)
    }

    @Test fun `retry methods request only their failed part`() = runTest {
        val requests = mutableListOf<String>()
        var modelsFail = true
        var projectsFail = true
        val project = ChatProject("project", "Project", "org")
        val choices = choices(
            models = {
                requests += "models"
                if (modelsFail) throw IOException("models offline") else catalog("model")
            },
            projects = {
                requests += "projects"
                if (projectsFail) throw IOException("projects offline") else listOf(project)
            },
        )
        choices.loadTarget("org")
        assertEquals(listOf("models", "projects"), requests)
        assertTrue(choices.models is Choices.Failed)
        assertTrue(choices.projects is Choices.Failed)

        modelsFail = false
        choices.retryModels()
        assertEquals(listOf("models", "projects", "models"), requests)
        assertEquals(Choices.Loaded(catalog("model").options), choices.models)
        assertTrue(choices.projects is Choices.Failed)

        projectsFail = false
        choices.retryProjects()
        assertEquals(listOf("models", "projects", "models", "projects"), requests)
        assertEquals(Choices.Loaded(listOf(project)), choices.projects)
    }

}
