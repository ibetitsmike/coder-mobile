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
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

internal sealed interface Choices<out T> {
    data object Loading : Choices<Nothing>
    data class Failed(val error: Exception) : Choices<Nothing>
    data class Loaded<T>(val items: List<T>) : Choices<T>
}

/** One list to choose from. A load that [clear] overtook changes nothing. */
private class ChoiceLoad<T> {
    var state by mutableStateOf<Choices<T>>(Choices.Loading)
        private set
    private var running: Any? = null

    fun clear() {
        running = null
        state = Choices.Loading
    }

    suspend fun load(fetch: suspend () -> List<T>) {
        if (running != null || state is Choices.Loaded) return
        val mine = Any()
        running = mine
        state = Choices.Loading
        try {
            val loaded = try {
                Choices.Loaded(fetch())
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Choices.Failed(e)
            }
            if (running === mine) state = loaded
        } finally {
            if (running === mine) running = null
        }
    }
}

internal class AutomationChoices(
    private val viewer: String,
    private val canCreate: suspend () -> List<Organization>,
    private val loadCatalog: suspend (organization: String) -> ModelCatalog,
    private val loadAllProjects: suspend () -> List<ChatProject>,
    private val loadChatPage: suspend (organization: String, offset: Int, search: String) -> ChatPage,
) {
    private val organizationLoad = ChoiceLoad<Organization>()
    private val modelLoad = ChoiceLoad<ChatModel>()
    private val projectLoad = ChoiceLoad<ChatProject>()

    val organizations get() = organizationLoad.state
    val models get() = modelLoad.state
    val projects get() = projectLoad.state
    var chats by mutableStateOf<Choices<ChatSummary>>(Choices.Loading)
        private set
    var moreChats by mutableStateOf(false)
        private set
    var loadingMore by mutableStateOf(false)
        private set
    var moreFailed by mutableStateOf(false)
        private set

    private var targetOrganization: String? = null
    private var chatVersion = 0
    private var chatSearch = ""
    private var nextChatOffset = 0

    private data class ChatBatch(
        val items: List<ChatSummary>,
        val offset: Int,
        val more: Boolean,
    )

    suspend fun loadOrganizations() = organizationLoad.load(canCreate)

    /** Drops what another organization offered. Needs no connection. */
    fun selectOrganization(organization: String) {
        if (targetOrganization == organization) return
        targetOrganization = organization
        modelLoad.clear()
        projectLoad.clear()
        clearChats()
    }

    suspend fun loadTarget(organization: String) {
        selectOrganization(organization)
        coroutineScope {
            launch(start = CoroutineStart.UNDISPATCHED) { retryModels() }
            launch(start = CoroutineStart.UNDISPATCHED) { retryProjects() }
        }
    }

    suspend fun retryModels() {
        val organization = targetOrganization ?: return
        // The source decodes the catalog with includeUnavailable = false.
        modelLoad.load { loadCatalog(organization).options }
    }

    suspend fun retryProjects() {
        val organization = targetOrganization ?: return
        projectLoad.load { loadAllProjects().filter { it.organization == organization } }
    }

    private fun fits(chat: ChatSummary, organization: String): Boolean =
        chat.ownerId == viewer && chat.organizationId == organization &&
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
            val page = loadChatPage(organization, offset, search)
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

    private fun clearChats() {
        chatVersion++
        nextChatOffset = 0
        moreChats = false
        moreFailed = false
        loadingMore = false
        chats = Choices.Loading
    }

    private fun show(batch: ChatBatch) {
        chats = Choices.Loaded(batch.items)
        nextChatOffset = batch.offset
        moreChats = batch.more
    }

    suspend fun loadChats(organization: String, search: String) {
        selectOrganization(organization)
        clearChats()
        chatSearch = search
        val mine = chatVersion
        try {
            val batch = readChats(organization, search, 0, emptyList(), mine)
            if (mine == chatVersion) show(batch)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (mine == chatVersion) chats = Choices.Failed(e)
        }
    }

    suspend fun loadMoreChats() {
        if (loadingMore || !moreChats) return
        val organization = targetOrganization ?: return
        val loaded = chats as? Choices.Loaded ?: return
        val mine = chatVersion
        loadingMore = true
        moreFailed = false
        try {
            val batch = readChats(organization, chatSearch, nextChatOffset, loaded.items, mine)
            if (mine == chatVersion) show(batch)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (mine == chatVersion) moreFailed = true
        } finally {
            if (mine == chatVersion) loadingMore = false
        }
    }
}
