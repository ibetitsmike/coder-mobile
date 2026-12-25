package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

// The Settings rows that depend on the deployment. Null until an answer is known.
internal class SettingsRows(private val session: Session) {
    // Shows for admins or when any provider key exists (ChatsSidebar.tsx:235-241).
    var secrets by mutableStateOf<Boolean?>(null)
        private set

    // Shows while personal overrides are enabled (ChatsSidebar.tsx:563-565).
    var agents by mutableStateOf<Boolean?>(null)
        private set

    // Shows for people who can open the dashboard's page (SettingsPanel.tsx:118-131).
    var managesAgents by mutableStateOf(false)
        private set

    // Values of the root's rows (DECISIONS O4). Null shows none, while a value
    // loads and after it failed.
    var defaultModel by mutableStateOf<String?>(null)
        private set
    var skills by mutableStateOf<Int?>(null)
        private set
    var mcpSignIns by mutableStateOf<McpSignIns?>(null)
        private set

    val known get() = secrets != null && agents != null
    private val loading = Mutex()

    // A failed answer keeps the last one.
    suspend fun load() = loading.withLock {
        coroutineScope {
            val admin = async { session.agentAdmin() }
            val keys = async {
                optionalRequest { decodeProviderKeys(session.get(session.account.origin.providerKeys())).isNotEmpty() }
            }
            val overrides = async { optionalRequest { session.defaultOverridesEnabled() } }
            admin.await()?.let { managesAgents = it.agents }
            val answers = listOf(admin.await()?.deployment, keys.await())
            (if (true in answers) true else if (null in answers) null else false)?.let { secrets = it }
            overrides.await()?.let { agents = it }
        }
    }

    // The values the pages behind the rows open with: those of the default organization.
    suspend fun loadValues() = coroutineScope {
        val origin = session.account.origin
        launch { skills = optionalRequest { managedSkills(session.get(PersonalSkillRequests(origin).list)).size } }
        val organization = optionalRequest { session.memberOrganizations() }?.firstOrNull()?.id
        launch {
            defaultModel = organization?.let { id ->
                optionalRequest { ModelCatalog.decode(session.get(origin.models(id)), id, includeUnavailable = true) }
            }?.let { it.model(it.defaultId)?.label }
        }
        launch {
            mcpSignIns = organization?.let { id ->
                optionalRequest { McpServers.decode(session.get(origin.mcpServers(id)), null).enabled }
            }?.filter { it.oauth }?.ifEmpty { null }?.let { servers -> McpSignIns(servers.count { it.connected }, servers.size) }
        }
    }
}

// The servers with OAuth the user signed in to, out of all of them.
internal data class McpSignIns(val connected: Int, val total: Int)
