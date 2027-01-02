package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.ChatProject
import com.coder.agents.chats.ChatSummary
import com.coder.agents.wire.validResourceId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import okhttp3.Request

/** The automations that send to one chat or start their chats in one project, without sharing the Settings list's state. */
internal class LinkedAutomations(
    private val origin: HttpUrl,
    private val send: suspend (Request) -> String,
    private val offered: () -> Boolean = { true },
    private val online: () -> Boolean = { true },
    private val demo: Boolean = false,
) {
    var rows by mutableStateOf<List<Automation>?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var loading by mutableStateOf(false)
        private set

    private data class Key(val id: String, val organization: String?, val automation: String?)

    private val turn = Mutex()
    @Volatile private var version = 0L
    private var current: Key? = null

    suspend fun load(chat: ChatSummary) = load(Key(chat.id, chat.organizationId, chat.automationId)) { automation ->
        val target = automation.target
        automation.id == chat.automationId || target is AutomationTarget.ExistingChat && target.id == chat.id
    }

    suspend fun load(project: ChatProject) = load(Key(project.id, project.organization, null)) {
        (it.target as? AutomationTarget.NewChat)?.project == project.id
    }

    private suspend fun load(key: Key, belongs: (Automation) -> Boolean) {
        val (changed, mine) = synchronized(this) {
            val changed = current != key
            current = key
            changed to ++version
        }
        if (changed) {
            rows = null
            failed = false
        }
        val organization = key.organization?.takeIf(::validResourceId)
        if (!offered() || demo || !online() || organization == null) {
            if (mine == version) loading = false
            return
        }
        turn.withLock {
            if (mine != version) return@withLock
            loading = true
            try {
                val body = send(AutomationRequests(origin, organization).list())
                val linked = decodeAutomations(body).filter(belongs)
                if (mine != version) return@withLock
                rows = linked
                failed = false
            } catch (e: CancellationException) {
                throw e
            } catch (e: HttpFailure) {
                if (mine != version) return@withLock
                if (e.status == 404) {
                    rows = emptyList()
                    failed = false
                } else {
                    failed = true
                }
            } catch (_: Exception) {
                if (mine == version) failed = true
            } finally {
                if (mine == version) loading = false
            }
        }
    }
}
