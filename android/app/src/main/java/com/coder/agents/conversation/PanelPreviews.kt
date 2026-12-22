package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.chats.optional
import com.coder.agents.git.GitPanel
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONArray
import org.json.JSONObject

// A preview tab the user opened, stored with the web's other panel tabs
// (site/src/pages/AgentsPage/utils/rightPanelTabs.ts).
internal data class PanelPreviewTab(
    val id: String,
    val label: String,
    val workspaceId: String,
    val agentName: String,
    val slug: String,
    val urlPath: String? = null,
) {
    companion object {
        // createUserRightPanelTabId("preview").
        fun make(target: AppPreviewTarget) = PanelPreviewTab("preview-${UUID.randomUUID()}",
            target.title, target.workspaceId, target.agentName, target.slug, target.urlPath)
    }

    // The same preview: openPreviewTab (AgentChatPageView.tsx:577-583).
    fun opens(target: AppPreviewTarget) =
        agentName == target.agentName && slug == target.slug && urlPath == target.urlPath

    fun target() = AppPreviewTarget(id, label, workspaceId, agentName, slug, urlPath)

    fun encode(): JSONObject {
        val row = JSONObject().put("id", id).put("kind", "preview").put("label", label)
            .put("workspaceId", workspaceId).put("agentName", agentName).put("slug", slug)
        urlPath?.let { row.put("urlPath", it) }
        return row
    }
}

// The saved user tabs of one chat's panel: terminals first, then previews,
// then entries of kinds this app does not open. One owner keeps a write for
// one kind from dropping the others.
internal class PanelTabs(
    chatId: String,
    private val state: StateFlow<ConversationView>,
    read: (String) -> String?,
    private val write: (String, String?) -> Unit,
) {
    private val tabsKey = "agents.right-panel-tabs.$chatId"
    val terminals = mutableListOf<PanelTerminalTab>()
    val previews = mutableListOf<PanelPreviewTab>()
    private val others: List<JSONObject>

    init {
        val (savedTerminals, savedPreviews, savedOthers) = decodePanelTabs(read(tabsKey))
        terminals += savedTerminals
        previews += savedPreviews
        others = savedOthers
    }

    fun save() {
        val tabs = JSONArray()
        terminals.forEach { tabs.put(it.encode()) }
        previews.forEach { tabs.put(it.encode()) }
        others.forEach(tabs::put)
        persist(tabsKey, tabs.toString())
    }

    fun persist(key: String, value: String) {
        if (state.value.record?.archived != true) write(key, value)
    }
}

// Entries that are not terminals or previews stay as written, so an edit here
// keeps them.
internal fun decodePanelTabs(value: String?): Triple<List<PanelTerminalTab>, List<PanelPreviewTab>, List<JSONObject>> {
    val array = value?.let { raw -> runCatching { JSONArray(raw) }.getOrNull() }
        ?: return Triple(emptyList(), emptyList(), emptyList())
    val terminals = mutableListOf<PanelTerminalTab>()
    val previews = mutableListOf<PanelPreviewTab>()
    val others = mutableListOf<JSONObject>()
    for (index in 0 until array.length()) {
        val entry = array.optJSONObject(index) ?: continue
        val terminal = entry.terminalTab()
        val preview = if (terminal == null) entry.previewTab() else null
        when {
            terminal != null -> terminals += terminal
            preview != null -> previews += preview
            else -> others += entry
        }
    }
    return Triple(terminals, previews, others)
}

private fun JSONObject.terminalTab(): PanelTerminalTab? {
    if (optional("kind") != PanelTerminalTab.builtInId) return null
    val id = optional("id") ?: return null
    val token = optional("reconnectionToken") ?: return null
    return PanelTerminalTab(id, optional("label"), token, optional("initialCommand"), optional("sourceAppId"))
}

// isUserRightPanelTab (rightPanelTabs.ts:91-145) for previews: a label, the
// workspace, a nonempty agent and a slug.
private fun JSONObject.previewTab(): PanelPreviewTab? {
    if (optional("kind") != "preview") return null
    val id = optional("id") ?: return null
    val label = optional("label") ?: return null
    val workspaceId = optional("workspaceId") ?: return null
    val agentName = optional("agentName")?.takeIf { it.isNotEmpty() } ?: return null
    val slug = optional("slug") ?: return null
    return PanelPreviewTab(id, label, workspaceId, agentName, slug, optional("urlPath"))
}

// What the panel needs to show previews: whether the deployment has the
// open-preview experiment, and a preview model for a tab (iOS
// PanelPreviewSupport).
internal class PanelPreviewSupport(
    val isEnabled: () -> Boolean,
    val makeModel: (PanelPreviewTab) -> PreviewModel?,
)

// previewAccess with the chat's workspace and agent (ChatWorkspaceContext).
internal data class PreviewAccess(
    val workspaceId: String,
    val agentName: String,
    // Why this reader cannot open previews here; null when they can.
    val unavailableReason: Int? = null,
)

// The open_preview header action (OpenPreviewTool.tsx:87-108).
internal sealed interface PreviewAction {
    // The "Open preview" button.
    data class Open(val target: AppPreviewTarget) : PreviewAction

    // Secondary text in place of the button.
    data class Unavailable(val reason: Int) : PreviewAction
}

// previewUnavailableReason (OpenPreviewTool.tsx:52-61): reject MCP results
// even if coderd stops prefixing MCP tool names, then previews of another
// workspace or agent.
internal fun previewUnavailableReason(preview: AppPreviewTarget, workspaceId: String?, agentName: String?,
    mcpServerConfigId: String?): Int? = when {
    mcpServerConfigId != null -> R.string.preview_mcp_only
    preview.workspaceId != workspaceId || preview.agentName != agentName -> R.string.preview_other_workspace
    else -> null
}

// The preview tabs of one chat's panel (iOS ChatPanelModel). Their web views
// live here, so a tab switch, a rotation or leaving the chat keeps the page.
internal class PanelPreviews(
    private val chatId: String,
    private val state: StateFlow<ConversationView>,
    private val panel: MutableStateFlow<GitPanel?>,
    private val support: PanelPreviewSupport,
    private val userTabs: PanelTabs,
    private val userId: String,
    private val read: (String) -> String?,
    private val write: (String, String?) -> Unit,
) {
    private val activeKey = "agents.last-active-tab.$chatId"
    private var selectedId by mutableStateOf(read(activeKey))
    private var hosts by mutableStateOf(emptyMap<String, PreviewModel>())
    private val recency = mutableListOf<String>()

    companion object {
        // At most this many previews keep a live web view per chat; showing
        // another tears down the least recently shown one, which loads again
        // when shown.
        const val liveLimit = 3
    }

    // The saved preview tabs this chat shows: validateUserRightPanelTabs
    // (rightPanelTabs.ts:165-171) keeps one only with the experiment on, for
    // the chat's workspace, while that workspace has its agent.
    val tabs: List<PanelPreviewTab>
        get() {
            if (!support.isEnabled()) return emptyList()
            val current = state.value
            val workspaceId = current.record?.workspaceId ?: return emptyList()
            val agent = current.boundAgent?.name ?: return emptyList()
            return userTabs.previews.filter { it.workspaceId == workspaceId && it.agentName == agent }
        }

    val active: PanelPreviewTab?
        get() = tabs.let { list -> list.firstOrNull { it.id == selectedId } ?: list.firstOrNull() }

    fun select(id: String) {
        selectedId = id
        persist(activeKey, id)
        panel.update { (it ?: GitPanel()).copy(tab = PanelTab.Preview) }
    }

    // openPreviewTab (AgentChatPageView.tsx:575-606): the same preview again
    // takes the call's title and loads again; a new one is added. Either way
    // the panel shows it.
    fun open(target: AppPreviewTarget) {
        val existing = tabs.firstOrNull { it.opens(target) }
        if (existing != null) {
            val index = userTabs.previews.indexOfFirst { it.id == existing.id }
            if (index >= 0) userTabs.previews[index] = PanelPreviewTab.make(target).copy(id = existing.id)
            userTabs.save()
            drop(existing.id)
            select(existing.id)
            return
        }
        val tab = PanelPreviewTab.make(target)
        userTabs.previews += tab
        userTabs.save()
        select(tab.id)
    }

    // The neighbor to the left, else to the right, becomes active; closing
    // the last preview returns to Summary.
    fun close(id: String) {
        val before = tabs
        val wasActive = active?.id == id
        drop(id)
        userTabs.previews.removeAll { it.id == id }
        userTabs.save()
        if (!wasActive) return
        val index = before.indexOfFirst { it.id == id }
        val next = if (index > 0) before.getOrNull(index - 1) else before.getOrNull(index + 1)
        selectedId = next?.id
        // A preview can close while the panel is closed or shows another tab.
        val shown = panel.value?.tab ?: savedTab(read(activeKey))
        if (shown != PanelTab.Preview) return
        if (next == null) {
            persist(activeKey, "summary")
            panel.update { it?.copy(tab = PanelTab.Summary) }
        } else {
            persist(activeKey, next.id)
        }
    }

    // The tab's preview, built the first time the tab is shown, as the web
    // loads a restored tab only once it is active (PreviewPanel.tsx:21-26).
    fun model(tab: PanelPreviewTab): PreviewModel? {
        hosts[tab.id]?.let { host ->
            recency.removeAll { it == tab.id }
            recency += tab.id
            return host
        }
        val host = support.makeModel(tab) ?: return null
        hosts = hosts + (tab.id to host)
        recency += tab.id
        while (recency.size > liveLimit) {
            val oldest = recency.removeAt(0)
            hosts[oldest]?.release()
            hosts = hosts - oldest
        }
        return host
    }

    // The agent the preview runs on is connected (PreviewPanel.tsx:28-34).
    fun agentConnected(tab: PanelPreviewTab) =
        state.value.workspace?.agents?.values?.firstOrNull { it.name == tab.agentName }?.connected == true

    // getPreviewAccess (OpenPreviewTool.tsx:89-103): nothing unless the
    // open-preview experiment is on and the chat has a workspace and an
    // agent; only the workspace owner may open.
    fun access(view: ConversationView): PreviewAccess? {
        if (!support.isEnabled() || view.workspace == null) return null
        val agent = view.boundAgent ?: return null
        val workspaceId = view.record?.workspaceId ?: return null
        val reason = if (view.workspace.ownerId == userId) null else R.string.preview_owner_only
        return PreviewAccess(workspaceId, agent.name, reason)
    }

    internal fun disconnect() {
        hosts.values.forEach { it.release() }
        hosts = emptyMap()
        recency.clear()
    }

    private fun drop(id: String) {
        hosts[id]?.release()
        hosts = hosts - id
        recency.removeAll { it == id }
    }

    private fun persist(key: String, value: String) = userTabs.persist(key, value)
}
