package com.coder.agents.conversation

import com.coder.agents.auth.Session
import com.coder.agents.workspaces.AgentApp
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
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
        val agent = bound.agents[record?.agent] ?: return null
        if (agent.name.isBlank() || bound.name.isBlank() || bound.owner.isBlank()) return null
        return agent
    }

// The agent whose ports the panel polls (ChatPanelModel.portsAgentID over
// canShowPortForwarding, usePortsData.ts:17-24).
internal val ConversationView.portsAgentID: String?
    get() {
        val agent = portForwardAgent ?: return null
        val wildcard = proxyWildcard ?: return null
        if (wildcard.isBlank() || "port_forwarding_helper" !in agent.displayApps || !agent.connected) return null
        return agent.id
    }

// The session token placeholder the backend substitutes in external app URLs
// (apps.ts SESSION_TOKEN_PLACEHOLDER).
internal const val sessionTokenPlaceholder = "\$SESSION_TOKEN"

// getAppHref (site/src/modules/apps/apps.ts:131-168) for the panel's bound
// workspace and agent. An external app that wants a session token, or whose
// URL does not parse, has no link (WorkspaceAppLink.blocked).
internal fun panelAppUrl(app: AgentApp, workspace: BoundWorkspace, agent: BoundAgent,
    origin: HttpUrl, wildcard: String?): HttpUrl? {
    if (app.external) {
        val url = app.url ?: return null
        if (sessionTokenPlaceholder in url && !url.startsWith("http")) return null
        return url.toHttpUrlOrNull()
    }
    if (app.command != null) return null
    if (wildcard?.isNotBlank() == true && app.subdomain && app.subdomainName != null) {
        return "${origin.scheme}://${wildcard.replace("*", app.subdomainName)}/".toHttpUrlOrNull()
    }
    // The backend redirects a path app without the trailing slash.
    return origin.newBuilder().encodedPath("/").addPathSegment("@${workspace.owner}")
        .addPathSegment("${workspace.name}.${agent.name}").addPathSegment("apps").addPathSegment(app.slug)
        .addPathSegment("").build()
}

internal val ConversationView.portForwardHost: PortForwardHost?
    get() {
        val host = proxyWildcard ?: return null
        val bound = workspace ?: return null
        val agent = portForwardAgent ?: return null
        return PortForwardHost(host, agent.name, bound.name, bound.owner)
    }
