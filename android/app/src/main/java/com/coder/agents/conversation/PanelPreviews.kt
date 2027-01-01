package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.git.GitPanel
import java.util.UUID
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONObject

// A [waiting] tab was published by the agent and loads nothing until the reader opens it.
internal data class PanelPreviewTab(val id: String, val target: AppPreviewTarget, val waiting: Boolean = false) {
    fun encode(): JSONObject = JSONObject().put("id", id).put("kind", "preview").put("label", target.title)
        .put("workspaceId", target.workspaceId).put("agentName", target.agentName).put("slug", target.slug)
        .putOpt("urlPath", target.urlPath).putOpt("waiting", true.takeIf { waiting })
}

// The saved title was checked when its tool call was opened.
internal fun JSONObject.previewTab(): PanelPreviewTab? {
    fun text(key: String) = opt(key) as? String
    if (text("kind") != "preview" || has("urlPath") && text("urlPath") == null) return null
    return PanelPreviewTab(text("id") ?: return null, AppPreviewTarget(text("label") ?: return null,
        text("workspaceId") ?: return null, text("agentName")?.ifEmpty { null } ?: return null,
        text("slug") ?: return null, text("urlPath")), optBoolean("waiting"))
}

internal class PreviewSupport(
    val userId: String,
    // The deployment's open-preview experiment.
    val enabled: () -> Boolean,
    val load: suspend () -> Unit,
    val watch: suspend (AppPreviewTarget, PreviewAutoRefresh) -> Unit = { _, _ -> },
    val model: (AppPreviewTarget) -> PreviewModel,
)

// The preview tabs of one chat's panel (iOS ChatPanelModel). Their web views
// live here, so a tab switch, a rotation or leaving the chat keeps the page.
internal class PanelPreviews(
    chatId: String,
    private val state: StateFlow<ConversationView>,
    private val panel: MutableStateFlow<GitPanel?>,
    private val support: PreviewSupport,
    private val saved: SavedPanelTabs,
    private val read: (String) -> String?,
) {
    // Nobody collects while the chat is not on screen, so nothing opens then.
    val published = MutableSharedFlow<List<ChatMessage>>(extraBufferCapacity = 16)
    private val activeKey = "agents.last-active-tab.$chatId"
    private var selectedId by mutableStateOf(read(activeKey))

    // The least recently shown first.
    private val models = LinkedHashMap<String, PreviewModel>(4, 0.75f, true)
    // Refresh state belongs to the saved tab, not to a possibly evicted page.
    private val refreshes = mutableMapOf<String, PreviewAutoRefresh>()

    // Only previews of the chat's workspace, while it has their agent.
    val tabs: List<PanelPreviewTab>
        get() {
            val view = state.value
            if (!support.enabled() || view.workspace == null) return emptyList()
            val agents = view.workspace.agents.values.map { it.name }
            return saved.previews.filter { it.target.workspaceId == view.record?.workspaceId && it.target.agentName in agents }
        }

    val active get() = tabs.let { tabs -> tabs.firstOrNull { it.id == selectedId } ?: tabs.firstOrNull() }

    fun select(id: String) {
        if (saved.previews.any { it.id == id && it.waiting }) {
            saved.previews = saved.previews.map { if (it.id == id) it.copy(waiting = false) else it }
            saved.save()
        }
        selectedId = id
        saved.persist(activeKey, id)
        panel.update { (it ?: GitPanel()).copy(tab = PanelTab.Preview) }
    }

    // The same preview again takes the new title and loads again.
    fun open(target: AppPreviewTarget) = select(add(target, waiting = false).id)

    private fun same(target: AppPreviewTarget) = tabs.firstOrNull { it.target.copy(title = target.title) == target }

    private fun add(target: AppPreviewTarget, waiting: Boolean): PanelPreviewTab {
        val same = same(target)
        val tab = PanelPreviewTab(same?.id ?: "preview-${UUID.randomUUID()}", target, waiting && same?.waiting != false)
        val refresh = refreshes.getOrPut(tab.id) { PreviewAutoRefresh() }
        saved.previews = if (same == null) saved.previews + tab else saved.previews.map { if (it.id == tab.id) tab else it }
        saved.save()
        models[tab.id]?.reload()
        refresh.reopened()
        return tab
    }

    // A new preview only gets a tab. One the reader has opened loads again,
    // unless they are typing in it.
    fun addPublished(messages: List<ChatMessage>, view: ConversationView, typing: Boolean) {
        if (!available(view)) return
        for (publication in messages.flatMap { it.previewPublications() }) {
            if (blocked(publication.target, view, publication.mcpServerConfigId) != null) continue
            val current = panel.value?.tab == PanelTab.Preview && same(publication.target).let { it != null && it.id == active?.id }
            if (!typing || !current) add(publication.target, waiting = true)
        }
    }

    fun close(id: String) {
        val before = tabs
        val wasActive = active?.id == id
        models.remove(id)?.close()
        refreshes.remove(id)
        saved.previews = saved.previews.filter { it.id != id }
        saved.save()
        if (!wasActive) return
        val index = before.indexOfFirst { it.id == id }
        val next = before.getOrNull(index - 1) ?: before.getOrNull(index + 1)
        selectedId = next?.id
        saved.persist(activeKey, next?.id ?: "summary")
        if (next == null) panel.update { it?.copy(tab = PanelTab.Summary) }
    }

    fun autoRefresh(tab: PanelPreviewTab): PreviewAutoRefresh =
        refreshes.getOrPut(tab.id) { PreviewAutoRefresh() }

    suspend fun watch(tab: PanelPreviewTab, refresh: PreviewAutoRefresh) = support.watch(tab.target, refresh)

    fun model(tab: PanelPreviewTab): PreviewModel {
        models[tab.id]?.let { return it }
        return support.model(tab.target).also {
            models[tab.id] = it
            if (models.size > liveLimit) models.remove(models.keys.first())?.close()
        }
    }

    // Why the reader cannot open this preview here, or null when they can.
    fun blocked(target: AppPreviewTarget, view: ConversationView, mcpServer: String? = null): Int? = when {
        !mcpServer.isNullOrEmpty() -> R.string.preview_mcp_only
        target.workspaceId != view.record?.workspaceId || target.agentName != view.boundAgent?.name -> R.string.preview_other_workspace
        view.workspace?.ownerId != support.userId -> R.string.preview_owner_only
        else -> null
    }

    fun available(view: ConversationView) = support.enabled() && view.boundAgent != null

    suspend fun load() = support.load()

    fun disconnect() {
        models.values.forEach { it.close() }
        models.clear()
    }

    companion object {
        const val liveLimit = 3
    }
}
