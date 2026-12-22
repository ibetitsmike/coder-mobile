package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.optional
import com.coder.agents.git.GitPanel
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.terminal.newTerminalToken
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONArray
import org.json.JSONObject

// A terminal tab the user opened, stored with the web's other panel tabs
// (site/src/pages/AgentsPage/utils/rightPanelTabs.ts).
internal data class PanelTerminalTab(
    val id: String,
    val label: String? = null,
    val reconnectionToken: String,
    val initialCommand: String? = null,
    val sourceAppId: String? = null,
) {
    companion object {
        const val builtInId = "terminal"

        fun builtIn(token: String) = PanelTerminalTab(builtInId, reconnectionToken = token)

        // createUserRightPanelTabId("terminal").
        fun make(label: String? = null, initialCommand: String? = null, sourceAppId: String? = null) =
            PanelTerminalTab("terminal-${UUID.randomUUID()}", label, newTerminalToken(),
                initialCommand, sourceAppId)
    }
}

// nameUnlabeledTerminals: the unlabeled tabs are numbered by position, so
// closing one renumbers the rest.
internal data class PanelTerminalItem(val tab: PanelTerminalTab, val label: String)

internal inline fun namedTerminals(tabs: List<PanelTerminalTab>, name: (Int) -> String): List<PanelTerminalItem> {
    var number = 0
    return tabs.map { tab -> PanelTerminalItem(tab, tab.label ?: name(++number)) }
}

// Entries that are not terminals stay as written, so an edit here keeps them.
internal fun decodePanelTabs(value: String?): Pair<List<PanelTerminalTab>, List<JSONObject>> {
    val array = value?.let { raw -> runCatching { JSONArray(raw) }.getOrNull() }
        ?: return emptyList<PanelTerminalTab>() to emptyList()
    val terminals = mutableListOf<PanelTerminalTab>()
    val others = mutableListOf<JSONObject>()
    for (index in 0 until array.length()) {
        val entry = array.optJSONObject(index) ?: continue
        val tab = entry.terminalTab()
        if (tab == null) others += entry else terminals += tab
    }
    return terminals to others
}

private fun JSONObject.terminalTab(): PanelTerminalTab? {
    if (optional("kind") != PanelTerminalTab.builtInId) return null
    val id = optional("id") ?: return null
    val token = optional("reconnectionToken") ?: return null
    return PanelTerminalTab(id, optional("label"), token, optional("initialCommand"), optional("sourceAppId"))
}

private fun PanelTerminalTab.encode(): JSONObject {
    val row = JSONObject().put("id", id).put("kind", PanelTerminalTab.builtInId).put("reconnectionToken", reconnectionToken)
    label?.let { row.put("label", it) }
    initialCommand?.let { row.put("initialCommand", it) }
    sourceAppId?.let { row.put("sourceAppId", it) }
    return row
}

// The terminal tabs of one chat's panel (iOS ChatPanelModel). Their hosts live
// here, so a tab switch, a rotation or leaving the chat keeps the session.
internal class PanelTerminals(
    private val chatId: String,
    private val state: StateFlow<ConversationView>,
    private val panel: MutableStateFlow<GitPanel?>,
    private val terminalFor: (title: String, TerminalTarget) -> TerminalHost,
    private val read: (String) -> String?,
    private val write: (String, String?) -> Unit,
) {
    private val tabsKey = "agents.right-panel-tabs.$chatId"
    private val activeKey = "agents.last-active-tab.$chatId"
    private val hiddenKey = "agents.default-terminal-hidden.$chatId"
    private val tokenKey = "agents.default-terminal-reconnection-token.$chatId"

    private val otherTabs: List<JSONObject>
    private var userTabs by mutableStateOf(emptyList<PanelTerminalTab>())
    private var hidden by mutableStateOf(read(hiddenKey) == "true")
    private var builtInToken by mutableStateOf(read(tokenKey) ?: chatId)
    private var selectedId by mutableStateOf(read(activeKey))
    private val hosts = mutableMapOf<String, TerminalHost>()

    init {
        val (terminals, others) = decodePanelTabs(read(tabsKey))
        userTabs = terminals
        otherTabs = others
    }

    val canCreate get() = state.value.let { it.workspace?.status == "running" && it.boundAgent != null }

    // Every terminal needs the workspace and its agent.
    val tabs: List<PanelTerminalTab>
        get() {
            if (state.value.boundAgent == null) return emptyList()
            return if (hidden) userTabs else listOf(PanelTerminalTab.builtIn(builtInToken)) + userTabs
        }

    val active get() = tabs.let { tabs -> tabs.firstOrNull { it.id == selectedId } ?: tabs.firstOrNull() }

    fun select(id: String) {
        selectedId = id
        persist(activeKey, id)
        panel.update { (it ?: GitPanel()).copy(tab = PanelTab.Terminal) }
    }

    // Reopens a closed built-in terminal first, so there is no "Terminal 2"
    // without a "Terminal".
    fun create() {
        if (!canCreate) return
        if (hidden) {
            hidden = false
            persist(hiddenKey, "false")
            select(PanelTerminalTab.builtInId)
        } else add(PanelTerminalTab.make())
    }

    // A command app has one terminal tab.
    fun openApp(id: String, label: String, command: String) {
        if (!canCreate) return
        val open = userTabs.firstOrNull { it.sourceAppId == id }
        if (open != null) select(open.id) else add(PanelTerminalTab.make(label, command, id))
    }

    private fun add(tab: PanelTerminalTab) {
        userTabs += tab
        saveUserTabs()
        select(tab.id)
    }

    // A shell that ended gives the built-in terminal a new token, because the
    // old one would only replay the exit. Closing the tab keeps the session.
    fun close(id: String, ended: Boolean = false) {
        val before = tabs
        val wasActive = active?.id == id
        hosts.remove(id)?.close()
        if (id == PanelTerminalTab.builtInId) {
            if (ended) saveToken(newTerminalToken())
            hidden = true
            persist(hiddenKey, "true")
        } else {
            userTabs = userTabs.filter { it.id != id }
            saveUserTabs()
        }
        if (!wasActive) return
        val index = before.indexOfFirst { it.id == id }
        val next = before.getOrNull(index + 1) ?: before.getOrNull(index - 1)
        selectedId = next?.id
        // A shell can end while the panel is closed or shows another tab.
        val shown = panel.value?.tab ?: savedTab(read(activeKey))
        if (shown != PanelTab.Terminal) return
        persist(activeKey, next?.id ?: "git")
        if (next == null) panel.update { it?.copy(tab = PanelTab.Git) }
    }

    // A new session, because the agent keeps an ended one for a while.
    fun restart(id: String) {
        val token = newTerminalToken()
        if (id == PanelTerminalTab.builtInId) saveToken(token) else {
            userTabs = userTabs.map { if (it.id == id) it.copy(reconnectionToken = token) else it }
            saveUserTabs()
        }
        hosts[id]?.restart(token)
    }

    fun host(tab: PanelTerminalTab): TerminalHost? {
        val workspaceId = state.value.record?.workspaceId ?: return null
        val agent = state.value.boundAgent ?: return null
        val target = TerminalTarget(workspaceId, agent.id, tab.reconnectionToken, tab.initialCommand)
        hosts[tab.id]?.let { if (it.target == target) return it else it.close() }
        return terminalFor(tab.label.orEmpty(), target).also { host ->
            // An ended command keeps its output and the exit alert.
            if (tab.initialCommand == null) host.onExit = { close(tab.id, ended = true) }
            hosts[tab.id] = host
        }
    }

    fun disconnect() {
        hosts.values.forEach { it.close() }
        hosts.clear()
    }

    private fun saveToken(token: String) {
        builtInToken = token
        persist(tokenKey, token)
    }

    private fun saveUserTabs() {
        val tabs = JSONArray()
        userTabs.forEach { tabs.put(it.encode()) }
        otherTabs.forEach(tabs::put)
        persist(tabsKey, tabs.toString())
    }

    private fun persist(key: String, value: String) {
        if (state.value.record?.archived != true) write(key, value)
    }
}
