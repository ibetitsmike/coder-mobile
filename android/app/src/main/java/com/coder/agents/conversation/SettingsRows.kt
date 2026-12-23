package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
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

    val known get() = secrets != null && agents != null
    private val loading = Mutex()

    // A failed answer keeps the last one.
    suspend fun load() = loading.withLock {
        coroutineScope {
            val admin = async { session.sitePermission("editDeploymentConfig", "deployment_config", "update") }
            val keys = async {
                optionalRequest { decodeProviderKeys(session.get(session.account.origin.providerKeys())).isNotEmpty() }
            }
            val overrides = async { optionalRequest { session.defaultOverridesEnabled() } }
            val answers = listOf(admin.await(), keys.await())
            (if (true in answers) true else if (null in answers) null else false)?.let { secrets = it }
            overrides.await()?.let { agents = it }
        }
    }
}
