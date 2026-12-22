package com.coder.agents.terminal

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.coderHttp
import java.security.SecureRandom
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.WebSocket
import org.connectbot.terminal.ModifierManager
import org.connectbot.terminal.TerminalEmulator
import org.connectbot.terminal.TerminalEmulatorFactory
import org.connectbot.terminal.VTermKey

internal enum class TerminalKey(val code: Int?, val arrow: Boolean = false) {
    Escape(VTermKey.ESCAPE), Tab(VTermKey.TAB), Control(null),
    Up(VTermKey.UP, true), Down(VTermKey.DOWN, true), Left(VTermKey.LEFT, true), Right(VTermKey.RIGHT, true),
}

// VTERM_MOD_CTRL
private const val controlModifier = 4

// Without pings a terminal on a lost network would look connected for minutes.
private val terminalSockets by lazy { coderHttp.newBuilder().pingInterval(20, TimeUnit.SECONDS).build() }

// TERMINAL_IDLE_DETACH_MS (AgentsPage/components/TerminalPanel.tsx:23-24).
private const val idleDetach = 30_000L

// generateConnectionSessionId (site/src/utils/random.ts:49-51).
private fun newSessionId() = ByteArray(16).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }

internal fun newTerminalToken() = UUID.randomUUID().toString()

// One open terminal. It lives outside the screen so a rotation keeps the
// session and its output, which stay in memory only.
internal class TerminalHost(
    val title: String,
    var target: TerminalTarget,
    private val session: Session,
    private val scope: CoroutineScope,
    private val sockets: WebSocket.Factory = terminalSockets,
) {
    // The emulator arrives with the first render or output, not with the
    // host, so a hidden terminal holds no screen state.
    private class Screen(val pty: PtySession, makeEmulator: () -> TerminalEmulator) {
        val emulator by lazy(makeEmulator)
    }

    val agentId get() = target.agentId
    private val sessionId = newSessionId()
    private var size: TerminalSize? = null
    private var screen by mutableStateOf(newScreen())
    val emulator get() = screen.emulator
    val status get() = screen.pty.status
    var control by mutableStateOf(false)
        private set
    var expired by mutableStateOf(false)
        private set
    var onCopy: (String) -> Unit = {}
    // Runs once when the shell exits by itself, not when the host is closed.
    var onExit: (() -> Unit)? = null
    private var connection: Job? = null
    private var detaching: Job? = null

    val modifiers = object : ModifierManager {
        override fun isCtrlActive() = control
        override fun isAltActive() = false
        override fun isShiftActive() = false
        override fun clearTransients() { control = false }
    }

    private fun newScreen(): Screen {
        lateinit var screen: Screen
        val pty = PtySession(session, target, sessionId, sockets, size) { bytes ->
            withContext(Dispatchers.Default) { screen.emulator.writeInput(bytes) }
        }
        screen = Screen(pty) {
            TerminalEmulatorFactory.create(
                initialRows = size?.rows ?: 24,
                initialCols = size?.columns ?: 80,
                onKeyboardInput = { screen.pty.send(it.decodeToString()) },
                onResize = {
                    size = TerminalSize(it.rows, it.columns).also(screen.pty::resize)
                },
                // OSC 52 (WorkspaceTerminal.tsx:104-124).
                onClipboardCopy = { onCopy(it) },
                autoDetectUrls = true,
            )
        }
        return screen
    }

    fun attach() {
        detaching?.cancel()
        detaching = null
        if (connection != null || status is TerminalStatus.Exited) return
        val pty = screen.pty
        connection = scope.launch {
            try {
                pty.run()
                detaching?.cancel()
                detaching = null
                connection = null
                onExit?.invoke()
            } catch (_: SessionExpired) {
                expired = true
            }
        }
    }

    // A hidden terminal stays connected for a while, then drops its screen.
    // The agent sends the screen again on the next attach.
    fun detach() {
        if (connection == null || detaching != null) return
        detaching = scope.launch {
            delay(idleDetach)
            detaching = null
            reset()
        }
    }

    fun close() {
        detaching?.cancel()
        detaching = null
        connection?.cancel()
        connection = null
    }

    private fun reset() {
        close()
        control = false
        screen = newScreen()
    }

    // The web reloads the page, which attaches to the same session.
    fun refresh() {
        reset()
        attach()
    }

    // The agent keeps an exited session for a while, so the old token would
    // only exit again (TerminalPage.tsx restartSession).
    fun restart(token: String = newTerminalToken()) {
        target = target.copy(token = token)
        refresh()
    }

    fun press(key: TerminalKey) {
        if (key.code == null) {
            control = !control
            return
        }
        // Shells read Ctrl with an arrow as a move by word. Escape and Tab have
        // no form with Ctrl that they know.
        val modifiers = if (control && key.arrow) controlModifier else 0
        control = false
        emulator.dispatchKey(modifiers, key.code)
    }
}
