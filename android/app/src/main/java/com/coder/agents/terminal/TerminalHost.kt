package com.coder.agents.terminal

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.WindowHolder
import com.coder.agents.auth.Session
import com.coder.agents.auth.coderHttp
import com.coder.agents.workspaces.WorkspaceProxies
import java.security.SecureRandom
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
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

// TERMINAL_IDLE_DETACH_MS (AgentsPage/components/TerminalPanel.tsx:23-24).
internal const val idleDetach = 30_000L

private const val lateInput = 1_000L

// The longest text a program may copy at once.
internal const val copyLimit = 100_000

// generateConnectionSessionId (site/src/utils/random.ts:49-51).
internal fun newSessionId() = ByteArray(16).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }

internal fun newTerminalToken() = UUID.randomUUID().toString()

// One open terminal. It lives outside the screen so a rotation keeps the
// session and its output, which stay in memory only.
internal class TerminalHost(
    val title: String,
    target: TerminalTarget,
    private val session: Session,
    private val scope: CoroutineScope,
    private val sockets: WebSocket.Factory = coderHttp,
    private val proxies: WorkspaceProxies? = null,
) {
    // The emulator starts with the first render or output.
    private class Screen(val pty: PtySession, makeEmulator: () -> TerminalEmulator) {
        private val made = lazy(makeEmulator)
        val emulator by made
        val pictures = MutableStateFlow(0)

        // A closed emulator throws on input. The keyboard can still deliver some after the picture is gone.
        suspend fun end(connection: Job?) {
            connection?.join()
            pictures.first { it == 0 }
            delay(lateInput)
            if (made.isInitialized()) emulator.close()
        }
    }

    var target = target
        private set
    val agentId get() = target.agentId
    private val sessionId = newSessionId()
    @Volatile private var size: TerminalSize? = null
    @Volatile private var sizeHeld = false
    private var screen by mutableStateOf(newScreen())
    val emulator get() = screen.emulator
    val status get() = screen.pty.status
    var control by mutableStateOf(false)
        private set
    val holder = WindowHolder()
    var onCopy: (String) -> Unit = {}
    /** What a program wants to copy, until the user has answered. */
    var copyRequest by mutableStateOf<String?>(null)
        private set
    // The answer holds until the terminal starts a new session.
    private var mayCopy: Boolean? = null
    // The process ended by itself.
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
        val pty = PtySession(session, target, sessionId, sockets, size, proxies) { bytes ->
            withContext(Dispatchers.Default) { screen.emulator.writeInput(bytes) }
        }
        screen = Screen(pty) {
            TerminalEmulatorFactory.create(
                initialRows = size?.rows ?: 24,
                initialCols = size?.columns ?: 80,
                onKeyboardInput = { screen.pty.send(it.decodeToString()) },
                onResize = {
                    size = TerminalSize(it.rows, it.columns)
                    if (!sizeHeld) sendSize(screen)
                },
                // OSC 52 (WorkspaceTerminal.tsx:104-124).
                onClipboardCopy = { scope.launch { programCopies(it) } },
                autoDetectUrls = true,
            )
        }
        return screen
    }

    private fun sendSize(screen: Screen) { size?.let(screen.pty::resize) }

    /** During a pinch only the picture changes. The program gets the last size at the end. */
    fun holdSize(held: Boolean) {
        sizeHeld = held
        if (!held) sendSize(screen)
    }

    internal fun programCopies(text: String) {
        if (screens == 0 || text.isEmpty() || text.length > copyLimit) return
        when (mayCopy) {
            true -> onCopy(text)
            null -> copyRequest = text
            false -> {}
        }
    }

    fun answerCopy(allowed: Boolean) {
        val text = copyRequest ?: return
        copyRequest = null
        mayCopy = allowed
        if (allowed) onCopy(text)
    }

    // The windows that show it. One can attach before the other lets go.
    private var screens = 0

    fun attach() {
        screens++
        connect()
    }

    private fun connect() {
        detaching?.cancel()
        detaching = null
        if (connection != null || status is TerminalStatus.Exited) return
        val pty = screen.pty
        connection = scope.launch {
            pty.run()
            detaching?.cancel()
            detaching = null
            connection = null
            onExit?.invoke()
        }
    }

    // A hidden terminal stays connected for a while, then drops its screen.
    // The agent sends the screen again on the next attach.
    fun detach() {
        if (--screens > 0) return
        if (connection == null || detaching != null) return
        detaching = scope.launch {
            delay(idleDetach)
            detaching = null
            reset()
        }
    }

    /** Counts a picture of the emulator, which stays open until the returned function ran. */
    fun show(): () -> Unit {
        val pictures = screen.pictures
        pictures.value++
        return { pictures.value-- }
    }

    /** The end of this terminal, it cannot be shown again. */
    fun close() {
        detaching?.cancel()
        detaching = null
        val ended = screen
        val last = connection
        connection = null
        last?.cancel()
        scope.launch { ended.end(last) }
    }

    private fun reset() {
        close()
        control = false
        screen = newScreen()
    }

    // The web reloads the page, which attaches to the same session.
    fun refresh() {
        reset()
        connect()
    }

    // The agent keeps an exited session for a while, so the old token would
    // only exit again (TerminalPage.tsx restartSession).
    fun restart(token: String = newTerminalToken()) {
        target = target.copy(token = token)
        copyRequest = null
        mayCopy = null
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
