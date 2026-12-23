package com.coder.agents.conversation

import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.wire.featureVisible
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject

// Share the primary proxy across rapid chat switches. No browser region preference or latency probes on Android.
internal class WorkspaceProxy(private val session: Session, private val clock: TimeSource = TimeSource.Monotonic) {
    private val mutex = Mutex()
    private var loaded: TimeMark? = null
    private var cached: String? = null

    suspend fun wildcard(): String? = mutex.withLock {
        loaded?.let { if (it.elapsedNow() < 15.seconds) return@withLock cached }
        cached = optionalRequest {
            val origin = session.account.origin
            val admin = session.sitePermission("editWorkspaceProxies", "workspace_proxy", "create") == true
            val detailed = admin && optionalRequest {
                featureVisible(session.get(NewChatRequests(origin).entitlements), "workspace_proxy")
            } == true
            val path = if (detailed) "/api/v2/workspaceproxies" else "/api/v2/regions"
            JSONObject(session.get(origin.resolve(path)!!)).objects("regions")
                .firstOrNull { it.string("name") == "primary" }?.string("wildcard_hostname")?.ifBlank { null }
        }
        loaded = clock.markNow()
        cached
    }
}

// Discovery needs a complete binding, but it must not depend on the wildcard it fetches.
internal val ConversationView.portForwardAgent: BoundAgent?
    get() {
        val bound = workspace ?: return null
        val agent = boundAgent ?: return null
        if (agent.name.isBlank() || bound.name.isBlank() || bound.owner.isBlank()) return null
        return agent
    }

// canShowPortForwarding (usePortsData.ts).
internal val ConversationView.offersPorts get() =
    portForwardHost != null && boundAgent?.displayApps?.contains("port_forwarding_helper") == true

internal val ConversationView.portForwardHost: PortForwardHost?
    get() {
        val host = proxyWildcard ?: return null
        val bound = workspace ?: return null
        val agent = portForwardAgent ?: return null
        return PortForwardHost(host, agent.name, bound.name, bound.owner)
    }
