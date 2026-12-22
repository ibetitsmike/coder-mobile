package com.coder.agents.conversation

import com.coder.agents.chats.optional
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import java.util.UUID
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject

// A terminal tab the user opened: the terminal kind of the web's
// UserRightPanelTab (site/src/utils/rightPanelTabs.ts), stored under
// agents.right-panel-tabs.{chatId} in the web's shape.
internal data class PanelTerminalTab(
    val id: String,
    val label: String? = null,
    val reconnectionToken: String,
    val initialCommand: String? = null,
    val sourceAppId: String? = null,
) {
    companion object {
        const val builtInID = "terminal"

        fun builtIn(token: String) = PanelTerminalTab(builtInID, reconnectionToken = token)

        // createUserRightPanelTabId("terminal").
        fun make(label: String? = null, initialCommand: String? = null, sourceAppId: String? = null) =
            PanelTerminalTab("terminal-${UUID.randomUUID()}", label, UUID.randomUUID().toString(),
                initialCommand, sourceAppId)
    }
}

// A terminal tab as shown: nameUnlabeledTerminals numbers the unlabeled ones
// "Terminal", "Terminal 2", ... by position, so closing one renumbers the
// rest (site/src/pages/AgentChatPage/AgentChatPageView.tsx:903-919).
internal data class PanelTerminalItem(val tab: PanelTerminalTab, val label: String)

internal fun namedTerminals(tabs: List<PanelTerminalTab>, name: (Int) -> String): List<PanelTerminalItem> {
    var number = 0
    return tabs.map { tab -> PanelTerminalItem(tab, tab.label ?: name(++number)) }
}

// Decoding of agents.right-panel-tabs.{chatId} (rightPanelTabStorage.ts).
// Terminal entries become tabs, every other entry stays as written so tabs of
// kinds this app does not open survive an edit here.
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
    if (optional("kind") != PanelTerminalTab.builtInID) return null
    val id = optional("id") ?: return null
    val token = optional("reconnectionToken") ?: return null
    return PanelTerminalTab(id, optional("label"), token, optional("initialCommand"), optional("sourceAppId"))
}

private fun PanelTerminalTab.encode(): JSONObject {
    val row = JSONObject().put("id", id).put("kind", PanelTerminalTab.builtInID).put("reconnectionToken", reconnectionToken)
    label?.let { row.put("label", it) }
    initialCommand?.let { row.put("initialCommand", it) }
    sourceAppId?.let { row.put("sourceAppId", it) }
    return row
}

// The terminal tabs of one chat's panel (iOS ChatPanelModel). The hosts live
// here so a tab switch, a rotation or leaving the chat keeps the session.
internal class PanelTerminals(
    private val chatId: String,
    private val state: StateFlow<ConversationView>,
    private val terminalFor: ((title: String, TerminalTarget) -> TerminalHost)?,
    private val read: (String) -> String?,
    private val write: (String, String?) -> Unit,
    private val showTab: (PanelTab) -> Unit,
) {
    private val view get() = state.value
    private val agent get() = view.record?.agent?.let { id -> view.workspace?.agents?.get(id) }
    val hasTerminal get() = terminalFor != null
    val isRunning get() = view.workspace?.status == "running"
    val canCreateTerminal get() = hasTerminal && view.workspace != null && agent != null && isRunning

    private val userTerminals: MutableList<PanelTerminalTab>
    private val otherTabs: List<JSONObject>
    private var hidden: Boolean
    private var builtInToken: String
    private var activeTerminalID: String?
    private val hosts = mutableMapOf<String, TerminalHost>()

    init {
        val (terminals, others) = decodePanelTabs(read(tabsKey))
        userTerminals = terminals.toMutableList()
        otherTabs = others
        hidden = read(hiddenKey) == "true"
        builtInToken = read(tokenKey) ?: chatId
        val saved = read(activeKey)
        activeTerminalID = saved?.takeIf { it == PanelTerminalTab.builtInID || it.startsWith("terminal-") }
    }

    // The built-in Terminal, then the user's terminals; both need the
    // workspace and its agent (AgentChatPageView.tsx:381-405).
    val tabs: List<PanelTerminalTab>
        get() {
            if (view.workspace == null || agent == null) return emptyList()
            val builtIn = if (hidden) emptyList() else listOf(PanelTerminalTab.builtIn(builtInToken))
            return builtIn + userTerminals
        }

    val activeID get() = tabs.firstOrNull { it.id == activeTerminalID }?.id ?: tabs.firstOrNull()?.id

    // The value agents.last-active-tab.{chatId} holds for the Terminal tab
    // (ChatPanelModel.saveActiveTab).
    fun activeTabValue() = activeID ?: PanelTerminalTab.builtInID

    fun select(id: String) {
        activeTerminalID = id
        persist(activeKey, id)
        showTab(PanelTab.Terminal)
    }

    // "New terminal tab" reopens a closed built-in Terminal instead of adding
    // "Terminal 2" with no "Terminal" (AgentChatPageView.tsx:459-481).
    fun newTerminal() {
        if (!canCreateTerminal) return
        if (hidden) {
            hidden = false
            persist(hiddenKey, "false")
            select(PanelTerminalTab.builtInID)
            return
        }
        val tab = PanelTerminalTab.make()
        userTerminals += tab
        saveUserTabs()
        select(tab.id)
    }

    // A command app opens, or activates, its own terminal tab
    // (AgentChatPageView.tsx:511-535).
    fun openCommandApp(appId: String, command: String?, label: String?) {
        if (!canCreateTerminal || command == null) return
        userTerminals.firstOrNull { it.sourceAppId == appId }?.let { select(it.id); return }
        val tab = PanelTerminalTab.make(label = label, initialCommand = command, sourceAppId = appId)
        userTerminals += tab
        saveUserTabs()
        select(tab.id)
    }

    // A manual close preserves the built-in token. A shell exit rotates it,
    // because reattaching to the exited session would replay its exit.
    fun closeTerminal(id: String, shellExit: Boolean = false) {
        val tabs = tabs
        val wasActive = activeID == id
        hosts.remove(id)?.close()
        if (id == PanelTerminalTab.builtInID) {
            if (shellExit) {
                builtInToken = UUID.randomUUID().toString()
                persist(tokenKey, builtInToken)
            }
            hidden = true
            persist(hiddenKey, "true")
        } else {
            userTerminals.removeAll { it.id == id }
            saveUserTabs()
        }
        if (!wasActive) return
        val index = tabs.indexOfFirst { it.id == id }
        val neighbor = tabs.getOrNull(index + 1) ?: tabs.getOrNull(index - 1)
        activeTerminalID = neighbor?.id
        if (neighbor != null) persist(activeKey, neighbor.id) else showTab(PanelTab.Git)
    }

    // "Restart" after the process exited: the tab gets a new session under a
    // new token (site/src/pages/workspaces/TerminalPage.tsx restartSession).
    fun restartTerminal(id: String) {
        val token = UUID.randomUUID().toString()
        if (id == PanelTerminalTab.builtInID) {
            builtInToken = token
            persist(tokenKey, token)
        } else {
            val index = userTerminals.indexOfFirst { it.id == id }
            if (index < 0) return
            userTerminals[index] = userTerminals[index].copy(reconnectionToken = token)
            saveUserTabs()
        }
        hosts[id]?.restart(token)
    }

    // The tab's terminal, kept while the tab exists so switching tabs
    // reattaches to the same emulator.
    fun host(tab: PanelTerminalTab): TerminalHost? {
        val factory = terminalFor ?: return null
        val workspaceId = view.record?.workspaceId ?: return null
        val agentId = agent?.id ?: return null
        val target = TerminalTarget(workspaceId, agentId, tab.reconnectionToken, tab.initialCommand)
        hosts[tab.id]?.takeIf { it.target == target }?.let { return it }
        hosts.remove(tab.id)?.close()
        val host = factory(tab.label ?: PanelTerminalTab.builtInID, target)
        host.onExit = { closeTerminal(tab.id, shellExit = true) }
        hosts[tab.id] = host
        return host
    }

    fun close() {
        hosts.values.toList().forEach { it.close() }
        hosts.clear()
    }

    private fun saveUserTabs() {
        val array = JSONArray()
        userTerminals.forEach { array.put(it.encode()) }
        otherTabs.forEach { array.put(it) }
        persist(tabsKey, array.toString())
    }

    // An archived chat writes nothing (ChatPanelModel.persist).
    private fun persist(key: String, value: String?) {
        if (view.record?.archived == true) return
        write(key, value)
    }

    private val tabsKey get() = "agents.right-panel-tabs.$chatId"
    private val activeKey get() = "agents.last-active-tab.$chatId"
    private val hiddenKey get() = "agents.default-terminal-hidden.$chatId"
    private val tokenKey get() = "agents.default-terminal-reconnection-token.$chatId"
}
