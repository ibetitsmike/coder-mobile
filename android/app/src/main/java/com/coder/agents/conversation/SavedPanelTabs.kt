package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.optional
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject

// The tabs the user opened in one chat's panel, in the web's shape
// (site/src/pages/AgentsPage/utils/rightPanelTabs.ts). Terminals and previews
// share the key, so both edit this one list. Other kinds stay as written.
internal class SavedPanelTabs(
    chatId: String,
    private val state: StateFlow<ConversationView>,
    read: (String) -> String?,
    private val write: (String, String?) -> Unit,
) {
    private val key = "agents.right-panel-tabs.$chatId"
    private val entries = read(key)?.let { runCatching { JSONArray(it) }.getOrNull() }
        ?.let { rows -> List(rows.length()) { rows.optJSONObject(it) }.filterNotNull() }.orEmpty()
    private val others = entries.filter { it.terminalTab() == null && it.previewTab() == null }
    var terminals by mutableStateOf(entries.mapNotNull { it.terminalTab() })
    var previews by mutableStateOf(entries.mapNotNull { it.previewTab() })

    fun save() {
        val tabs = JSONArray()
        terminals.forEach { tabs.put(it.encode()) }
        previews.forEach { tabs.put(it.encode()) }
        others.forEach(tabs::put)
        persist(key, tabs.toString())
    }

    // An archived chat writes nothing.
    fun persist(key: String, value: String) {
        if (state.value.record?.archived != true) write(key, value)
    }
}

private fun JSONObject.terminalTab(): PanelTerminalTab? {
    if (optional("kind") != PanelTerminalTab.builtInId) return null
    val id = optional("id") ?: return null
    val token = optional("reconnectionToken") ?: return null
    return PanelTerminalTab(id, optional("label"), token, optional("initialCommand"), optional("sourceAppId"))
}
