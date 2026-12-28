package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.setValue
import com.coder.agents.chats.ChatPage
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.wire.Organization
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import okhttp3.Request

internal class AutomationForms(
    private val feed: AutomationFeed,
    private val send: suspend (Request) -> String,
    private val scope: CoroutineScope,
    private val viewer: String = "",
    private val canCreate: suspend () -> List<Organization> = { emptyList() },
    private val models: suspend (String) -> ModelCatalog = { ModelCatalog(emptyList(), null, false) },
    private val projects: suspend () -> List<ChatProject> = { emptyList() },
    private val chats: suspend (String, Int, String) -> ChatPage = { _, _, _ -> ChatPage(emptyList(), 0) },
) {
    var open by mutableStateOf<AutomationEditor?>(null)
        private set

    val savedText: Flow<String?> = snapshotFlow { saved() }

    var choices by mutableStateOf<AutomationChoices?>(null)
        private set

    var createOrganizations by mutableStateOf<List<Organization>?>(null)
        private set

    private fun show(editor: AutomationEditor) {
        open = editor
        choices = AutomationChoices(viewer, canCreate, models, projects, chats)
    }

    fun create(organization: String, zone: String) {
        if (open?.saving == true) return
        show(AutomationEditor(feed, send, scope, AutomationForm.new(organization, zone)))
    }

    fun edit(automation: Automation) {
        if (open?.saving == true) return
        show(AutomationEditor(
            feed,
            send,
            scope,
            AutomationForm.of(automation),
            Edited(
                AutomationRef(automation.organizationId, automation.id),
                automation.kind,
                automation.enabled,
                automation.ownerId,
            ),
        ))
    }

    fun close() {
        open = null
        choices = null
    }

    fun saved(): String? {
        val text = open?.saved() ?: return null
        // The prompt is stored in both form and initial; oversized saved state cannot survive a process restart.
        return text.takeIf { it.length <= 100_000 }
    }

    fun restore(text: String) {
        if (open != null) return
        val restored = AutomationEditor.restore(text, feed, send, scope)
        if (restored == null) {
            choices = null
            return
        }
        show(restored)
    }

    suspend fun loadCreateOrganizations(online: Boolean = true) {
        if (!online) return
        val answer = try {
            canCreate()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
        if (answer != null) createOrganizations = answer
    }
}
