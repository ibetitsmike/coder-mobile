package com.coder.agents

import android.annotation.SuppressLint
import android.app.Application
import android.os.Bundle
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.Menu
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.core.view.WindowCompat
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelProvider.AndroidViewModelFactory
import androidx.lifecycle.ViewModelStore
import com.coder.agents.ui.KeyShortcut
import com.coder.agents.ui.LocalShortcutHandlers
import com.coder.agents.ui.ShortcutHandlers
import com.coder.agents.ui.theme.CoderTheme

/**
 * What every window of the app needs. The windows share one [SignInModel], and with it the
 * account, the drafts and the chat streams.
 */
abstract class AppWindow : ComponentActivity() {
    private val lease by viewModels<SignInLease>()
    internal val model: SignInModel by lazy { lease.model(application) }
    private val shortcuts = ShortcutHandlers()

    // Android asks here for a Ctrl key that nothing with focus used, so a terminal keeps its own.
    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean =
        KeyShortcut.of(keyCode, event.metaState)?.let(shortcuts::handle) == true || super.onKeyShortcut(keyCode, event)

    // Here only what nothing with focus used arrives. One press is one step.
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean =
        event.repeatCount == 0 && KeyShortcut.of(keyCode, event.metaState)?.takeIf { it.plain }?.let(shortcuts::handle) == true ||
            super.onKeyDown(keyCode, event)

    // Public in Activity. Only AndroidX's own override has the restriction.
    @SuppressLint("RestrictedApi")
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val shortcut = KeyShortcut.of(event.keyCode, event.metaState)?.takeIf { it.goesFirst }
        if (shortcut != null && event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0 && !shortcuts.inTerminal &&
            !(shortcut.scrolls && shortcuts.typing()) && shortcuts.handle(shortcut)
        ) return true
        return super.dispatchKeyEvent(event)
    }

    override fun onProvideKeyboardShortcuts(data: MutableList<KeyboardShortcutGroup>, menu: Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        shortcuts.group(resources)?.let(data::add)
    }

    override fun onStart() {
        super.onStart()
        startedWindows++
    }

    override fun onStop() {
        startedWindows--
        super.onStop()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        shortcuts.typing = { getSystemService(InputMethodManager::class.java).isAcceptingText }
        enableEdgeToEdge()
        // The bar with the tabs gives the system's three buttons their background.
        window.isNavigationBarContrastEnforced = false
        setRecentsScreenshotEnabled(false)
        setContent {
            val dark = when ((model.demo ?: model.signedIn)?.appearance) {
                Appearance.Light -> false
                Appearance.Dark -> true
                else -> isSystemInDarkTheme()
            }
            LaunchedEffect(dark) {
                val bars = WindowCompat.getInsetsController(window, window.decorView)
                bars.isAppearanceLightStatusBars = !dark
                bars.isAppearanceLightNavigationBars = !dark
            }
            CompositionLocalProvider(LocalShortcutHandlers provides shortcuts) {
                CoderTheme(dark) { Surface(Modifier.fillMaxSize()) { Content() } }
            }
        }
    }

    @Composable
    internal abstract fun Content()
}

/** The app's windows on screen. Main thread only. */
internal var startedWindows = 0
    private set

/** Keeps the shared model while a window exists, also while Android recreates that window. */
internal class SignInLease : ViewModel() {
    init { leases++ }

    fun model(application: Application) =
        ViewModelProvider(store, AndroidViewModelFactory.getInstance(application))[SignInModel::class.java]

    override fun onCleared() {
        if (--leases == 0) store.clear()
    }

    private companion object {
        val store = ViewModelStore()
        var leases = 0
    }
}

/** The window that shows a page or a terminal, of which there is one for all windows. */
internal class WindowHolder {
    var window by mutableStateOf<Any?>(null)
}
