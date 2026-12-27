package com.coder.agents.terminal

import com.coder.agents.auth.Session
import com.coder.agents.auth.SocketFrame
import com.coder.agents.auth.frames
import com.coder.agents.auth.optionalRequest
import com.coder.agents.auth.readFrames
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.WorkspaceProxies
import com.coder.agents.workspaces.string
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.Request
import okhttp3.WebSocket
import org.json.JSONObject

// The route chooses the workspace proxy until two handshakes fail, then uses
// the deployment directly until a socket opens again.
internal class PtyRoute(
    private val session: Session,
    private val target: TerminalTarget,
    private val sessionId: String,
    private val sockets: WebSocket.Factory,
    private val proxies: WorkspaceProxies?,
) {
    private val requests = BuildRequests(session.account.origin)

    private var failureCount = 0
    val failures: Int get() = failureCount

    suspend fun connect(size: TerminalSize, onFrame: suspend (SocketFrame) -> Unit): SocketFrame.Closing? {
        var closing: SocketFrame.Closing? = null
        val frameHandler: suspend (SocketFrame) -> Unit = { frame ->
            if (frame is SocketFrame.Open) failureCount = 0
            if (frame is SocketFrame.Closing) closing = frame
            onFrame(frame)
        }
        val url = requests.terminal(target, sessionId, size)
        val proxied = proxied(url)
        if (proxied == null) {
            session.readFrames(url, sockets, frameHandler)
        } else {
            // Counts as failed until it opens.
            failureCount++
            sockets.frames(proxied).collect(frameHandler)
        }
        return closing
    }

    // The same socket on the chosen workspace proxy, which gets a one-minute
    // token from the deployment and never the session's own token. Null asks for
    // the deployment itself: with the primary region, without a token, and after
    // two failed handshakes until a socket opens again.
    private suspend fun proxied(url: HttpUrl): Request? {
        if (failureCount >= failuresBeforePrimary) return null
        val proxies = proxies ?: return null
        // A connected terminal keeps its route, so the first one waits for the regions.
        if (!proxies.state.value.loaded) withTimeoutOrNull(proxyTimeout) { proxies.region.first() }
        val proxy = proxies.state.value.region?.proxyUrl ?: return null
        val foreign = url.newBuilder().scheme(proxy.scheme).host(proxy.host).port(proxy.port).build()
        val token = withTimeoutOrNull(proxyTimeout) {
            optionalRequest { JSONObject(session.request(requests.terminalToken(target, sessionId, foreign))).string("signed_token") }
        } ?: return null
        return Request.Builder().url(foreign.newBuilder().addQueryParameter(signedTokenParameter, token).build()).build()
    }

    private companion object {
        // codersdk.SignedAppTokenQueryParameter
        const val signedTokenParameter = "coder_signed_app_token_23db1dde"
        const val proxyTimeout = 10_000L
        const val failuresBeforePrimary = 2
    }
}
