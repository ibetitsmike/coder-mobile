package com.coder.agents.conversation

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

private val localHosts = setOf("localhost", "127.0.0.1", "0.0.0.0")

// The wildcard is a host with an optional port, never an authority with credentials or a path.
internal data class PortForwardHost(val wildcard: String, val agent: String, val workspace: String, val owner: String) {
    fun url(port: Int, https: Boolean): HttpUrl? =
        "${if (https) "https" else "http"}://localhost:$port/".toHttpUrlOrNull()?.let(::rewrite)

    fun rewrite(url: HttpUrl): HttpUrl? {
        if (url.host !in localHosts) return url
        if (url.username.isNotEmpty() || url.password.isNotEmpty()) return null
        val pattern = wildcard.substringBefore(':')
        if (pattern.length > 253 || '*' !in pattern || '%' in pattern) return null
        val port = if (':' !in wildcard) 443 else {
            val digits = wildcard.substringAfter(':')
            if (digits.any { it !in '0'..'9' }) return null
            digits.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
        }
        for (name in listOf(agent, workspace, owner)) {
            if (name.isBlank() || name.length > 253 || name.any { it in "%*:" }) return null
        }
        val subdomain = "${url.port}${if (url.isHttps) "s" else ""}--$agent--$workspace--$owner"
        val host = pattern.replace("*", subdomain)
        if (host.length > 253) return null
        return try {
            HttpUrl.Builder().scheme("https").host(host).port(port).encodedPath(url.encodedPath)
                .encodedQuery(url.encodedQuery?.ifEmpty { null }).build()
        } catch (_: IllegalArgumentException) {
            null
        }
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
        val host = region?.wildcard ?: return null
        val bound = workspace ?: return null
        val agent = portForwardAgent ?: return null
        return PortForwardHost(host, agent.name, bound.name, bound.owner)
    }
