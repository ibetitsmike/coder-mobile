package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSummary
import com.coder.agents.chats.pageLimit
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.wire.Organization
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

internal sealed interface Choices<out T> {
    data object Loading : Choices<Nothing>
    data class Failed(val error: Exception) : Choices<Nothing>
    data class Loaded<T>(val items: List<T>) : Choices<T>
}

internal class AutomationChoices(
    viewer: String,
    canCreate: suspend () -> List<Organization>,
    models: suspend (organization: String) -> ModelCatalog,
    projects: suspend () -> List<ChatProject>,
    chats: suspend (organization: String, offset: Int, search: String) -> ChatPage,
) {
    private val viewerId = viewer
    private val organizationLoader = canCreate
    private val modelLoader = models
    private val projectLoader = projects
    private val chatLoader = chats

    var organizations by mutableStateOf<Choices<Organization>>(Choices.Loading)
        private set
    var models by mutableStateOf<Choices<ChatModel>>(Choices.Loading)
        private set
    var projects by mutableStateOf<Choices<ChatProject>>(Choices.Loading)
        private set
    var chats by mutableStateOf<Choices<ChatSummary>>(Choices.Loading)
        private set
    var moreChats by mutableStateOf(false)
        private set
    var loadingMore by mutableStateOf(false)
        private set
    var moreFailed by mutableStateOf(false)
        private set

    private var chatVersion = 0
    private var chatOrganization = ""
    private var chatSearch = ""
    private var nextChatOffset = 0
    private var targetOrganization: String? = null
    private var modelsVersion = 0
    private var projectsVersion = 0
    private var organizationsLoading = false
    private var modelsLoading = false
    private var projectsLoading = false

    private data class ChatBatch(
        val items: List<ChatSummary>,
        val offset: Int,
        val more: Boolean,
    )

    private suspend fun <T> choice(block: suspend () -> List<T>): Choices<T> = try {
        Choices.Loaded(block())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Choices.Failed(e)
    }

    suspend fun loadOrganizations() {
        if (organizations is Choices.Loaded || organizationsLoading) return
        organizationsLoading = true
        organizations = Choices.Loading
        try {
            organizations = choice { organizationLoader() }
        } finally {
            organizationsLoading = false
        }
    }

    suspend fun loadTarget(organization: String) {
        if (targetOrganization != organization) {
            targetOrganization = organization
            modelsVersion++
            projectsVersion++
            modelsLoading = false
            projectsLoading = false
            models = Choices.Loading
            projects = Choices.Loading
        }
        coroutineScope {
            val requests = buildList {
                if (!modelsLoading && models !is Choices.Loaded) {
                    add(async(start = CoroutineStart.UNDISPATCHED) { loadModels(organization) })
                }
                if (!projectsLoading && projects !is Choices.Loaded) {
                    add(async(start = CoroutineStart.UNDISPATCHED) { loadProjects(organization) })
                }
            }
            requests.forEach { it.await() }
        }
    }

    suspend fun retryModels() {
        val organization = targetOrganization ?: return
        if (modelsLoading || models is Choices.Loaded) return
        loadModels(organization)
    }

    suspend fun retryProjects() {
        val organization = targetOrganization ?: return
        if (projectsLoading || projects is Choices.Loaded) return
        loadProjects(organization)
    }

    private suspend fun loadModels(organization: String) {
        val version = ++modelsVersion
        modelsLoading = true
        models = Choices.Loading
        try {
            // The source decodes the catalog with includeUnavailable = false.
            val loaded = choice { modelLoader(organization).options }
            if (version == modelsVersion && targetOrganization == organization) models = loaded
        } finally {
            if (version == modelsVersion) modelsLoading = false
        }
    }

    private suspend fun loadProjects(organization: String) {
        val version = ++projectsVersion
        projectsLoading = true
        projects = Choices.Loading
        try {
            val loaded = choice { projectLoader().filter { it.organization == organization } }
            if (version == projectsVersion && targetOrganization == organization) projects = loaded
        } finally {
            if (version == projectsVersion) projectsLoading = false
        }
    }

    private fun fits(chat: ChatSummary, organization: String): Boolean =
        chat.ownerId == viewerId && chat.organizationId == organization &&
            chat.parentId.isNullOrEmpty() && !chat.archived

    private suspend fun readChats(
        organization: String,
        search: String,
        start: Int,
        initial: List<ChatSummary>,
        version: Int,
    ): ChatBatch {
        val rows = initial.associateBy { it.id }.toMutableMap()
        var offset = start
        var more = false
        var pages = 0
        while (pages < 5) {
            if (version != chatVersion) return ChatBatch(rows.values.sortedByDescending { it.updatedAt }, offset, more)
            val page = chatLoader(organization, offset, search)
            pages++
            offset += page.rawCount
            more = page.rawCount >= pageLimit
            val fitting = page.rows.filter { fits(it, organization) }
            for (chat in fitting) {
                if (!rows.containsKey(chat.id)) rows[chat.id] = chat
            }
            if (fitting.isNotEmpty() || !more) break
        }
        return ChatBatch(rows.values.sortedByDescending { it.updatedAt }, offset, more)
    }

    suspend fun loadChats(organization: String, search: String) {
        val mine = ++chatVersion
        chatOrganization = organization
        chatSearch = search
        nextChatOffset = 0
        moreChats = false
        moreFailed = false
        loadingMore = false
        chats = Choices.Loading
        try {
            val batch = readChats(organization, search, 0, emptyList(), mine)
            if (mine != chatVersion) return
            chats = Choices.Loaded(batch.items)
            nextChatOffset = batch.offset
            moreChats = batch.more
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (mine == chatVersion) chats = Choices.Failed(e)
        }
    }

    suspend fun loadMoreChats() {
        if (loadingMore || !moreChats) return
        val loaded = chats as? Choices.Loaded ?: return
        val mine = chatVersion
        val organization = chatOrganization
        val search = chatSearch
        loadingMore = true
        moreFailed = false
        try {
            val batch = readChats(organization, search, nextChatOffset, loaded.items, mine)
            if (mine != chatVersion) return
            chats = Choices.Loaded(batch.items)
            nextChatOffset = batch.offset
            moreChats = batch.more
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (mine == chatVersion) moreFailed = true
        } finally {
            if (mine == chatVersion) loadingMore = false
        }
    }
}
