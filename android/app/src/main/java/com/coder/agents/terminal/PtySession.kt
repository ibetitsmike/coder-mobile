package com.coder.agents.terminal

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SocketFrame
import com.coder.agents.wire.jsonBody
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.WorkspaceProxies
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request
import okhttp3.WebSocket
import okio.ByteString.Companion.encodeUtf8
import org.json.JSONObject

// One reconnecting PTY session (docs/08 section 6.1). The same token attaches
// to the same session again. The command runs when the agent creates it.
internal data class TerminalTarget(
    val workspaceId: String,
    val agentId: String,
    val token: String,
    val command: String? = null,
    val buffered: Boolean = false,
)

internal data class TerminalSize(val rows: Int, val columns: Int)

internal sealed interface TerminalStatus {
    data object Initializing : TerminalStatus
    data object Connected : TerminalStatus
    data object Disconnected : TerminalStatus

    // The process ended, so the terminal does not reconnect. The code is null
    // when the agent does not know it.
    data class Exited(val code: Int?) : TerminalStatus
}

// The size the web asks for before it measured (WorkspaceTerminal.tsx:442-448).
private val unmeasured = TerminalSize(24, 80)

// coderd closes with this code when the process exited and puts the exit code
// in the reason (workspacesdk.ReconnectingPTYExitedCloseCode).
internal const val exitedCloseCode = 4000

// The web's ExponentialBackoff(1000, 6) doubles before its first wait.
private const val firstRetry = 2_000L
private const val lastRetry = 64_000L
private const val usageInterval = 60_000L

// The keyboard's animation resizes the terminal on every frame.
private const val resizeSettle = 80L
private const val measureTimeout = 500L

// The PTY protocol of WorkspaceTerminal.tsx (docs/08 section 6.2): input and
// size go out as binary frames of JSON, output comes back as raw bytes. Input
// typed while disconnected is dropped, as on the web.
internal class PtySession(
    private val session: Session,
    private val target: TerminalTarget,
    private val sessionId: String,
    private val sockets: WebSocket.Factory,
    size: TerminalSize?,
    private val proxies: WorkspaceProxies? = null,
    private val output: suspend (ByteArray) -> Unit,
) {
    var status by mutableStateOf<TerminalStatus>(TerminalStatus.Initializing)
        private set
    private val requests = BuildRequests(session.account.origin)
    private val size = MutableStateFlow(size)
    private var socket: WebSocket? = null
    private val route = PtyRoute(session, target, sessionId, sockets, proxies)

    // Stays connected until the caller is cancelled or the process exits.
    suspend fun run() = coroutineScope {
        withTimeoutOrNull(measureTimeout) { size.first { it != null } }
        var retry = firstRetry
        while (true) {
            val closing = try {
                connect { retry = firstRetry }
            } catch (_: IOException) {
                null
            }
            if (closing?.code == exitedCloseCode) {
                status = TerminalStatus.Exited(closing.reason.trim().toIntOrNull())
                return@coroutineScope
            }
            if (route.failures > 0) launch { proxies?.refetchIfStale() }
            status = TerminalStatus.Disconnected
            delay(retry)
            retry = (retry * 2).coerceAtMost(lastRetry)
        }
    }

    private suspend fun connect(onOpen: () -> Unit): SocketFrame.Closing? = coroutineScope {
        var closing: SocketFrame.Closing? = null
        val opened = CompletableDeferred<WebSocket>()
        val live = launch {
            val socket = opened.await()
            launch { reportUsage() }
            sendSizes(socket)
        }
        val onFrame: suspend (SocketFrame) -> Unit = { frame ->
            when (frame) {
                is SocketFrame.Open -> {
                    onOpen()
                    socket = frame.socket
                    status = TerminalStatus.Connected
                    opened.complete(frame.socket)
                }
                is SocketFrame.Bytes -> output(frame.value.toByteArray())
                is SocketFrame.Closing -> closing = frame
                is SocketFrame.Text -> {}
            }
        }
        try {
            closing = route.connect(size.value ?: unmeasured, onFrame)
        } finally {
            socket = null
            live.cancel()
        }
        closing
    }

    fun send(input: String) {
        if (input.isNotEmpty()) socket?.send(JSONObject().put("data", input).toString().encodeUtf8())
    }

    fun resize(next: TerminalSize) {
        if (next.rows > 0 && next.columns > 0) size.value = next
    }

    private suspend fun sendSizes(socket: WebSocket) {
        var sent: TerminalSize? = null
        size.filterNotNull().collectLatest { next ->
            if (sent != null) delay(resizeSettle)
            if (next == sent) return@collectLatest
            socket.send(JSONObject().put("height", next.rows).put("width", next.columns).toString().encodeUtf8())
            sent = next
        }
    }

    // The web's workspaceUsage query: on connect, then every minute
    // (site/src/api/queries/workspaces.ts:549-577).
    private suspend fun reportUsage() {
        val body = JSONObject().put("agent_id", target.agentId).put("app_name", "reconnecting-pty").jsonBody()
        val request = Request.Builder().url(requests.usage(target.workspaceId)).post(body).build()
        while (true) {
            try {
                session.request(request)
            } catch (_: IOException) {
                // The next report follows in a minute.
            }
            delay(usageInterval)
        }
    }
}
