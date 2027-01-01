package com.coder.agents.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Typeface
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.fromHtml
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.content.res.ResourcesCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.coder.agents.R
import com.coder.agents.conversation.PortForwardHost
import com.coder.agents.terminal.TerminalAlert
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalKey
import com.coder.agents.terminal.TerminalTextSize
import com.coder.agents.terminal.terminalAlert
import com.coder.agents.terminal.opensTerminalLinkDirectly
import com.coder.agents.terminal.terminalLink
import com.coder.agents.terminal.terminalTextSizes
import com.coder.agents.ui.theme.CoderTheme
import com.coder.agents.ui.theme.largeTextScale
import kotlin.math.roundToInt
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import org.connectbot.terminal.SelectionController
import org.connectbot.terminal.Terminal
import org.connectbot.terminal.UrlScanScope

// xterm.js's default palette, which the web keeps.
private val ansiPalette = longArrayOf(
    0xFF2E3436, 0xFFCC0000, 0xFF4E9A06, 0xFFC4A000, 0xFF3465A4, 0xFF75507B, 0xFF06989A, 0xFFD3D7CF,
    0xFF555753, 0xFFEF2929, 0xFF8AE234, 0xFFFCE94F, 0xFF729FCF, 0xFFAD7FA8, 0xFF34E2E2, 0xFFEEEEEC,
).map(Long::toInt).toIntArray()

// The share of the page an alert may take. A longer message scrolls in its
// row (DECISIONS P30).
private const val alertShare = 0.45f
private const val largeTextAlertShare = 0.6f
private val alertTextWidth = 200.dp
private const val keyboardSettle = 400L

@Composable
internal fun TerminalPage(host: TerminalHost, lifecycle: String?, forward: PortForwardHost?, onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onClose) {
                Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
            }
            Text(host.title, Modifier.weight(1f), style = CoderTheme.type.listTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        TerminalScreenBody(host, lifecycle, forward, Modifier.weight(1f)) { host.restart() }
    }
}

// The caller applies the window insets.
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun TerminalScreenBody(host: TerminalHost, lifecycle: String?, forward: PortForwardHost?,
    modifier: Modifier, onRestart: () -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(host, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            host.attach()
            try {
                awaitCancellation()
            } finally {
                host.detach()
            }
        }
    }
    DisposableEffect(host, context) {
        val copy = context::copyTerminalText
        host.onCopy = copy
        // Another window can have it by now.
        onDispose { if (host.onCopy === copy) host.onCopy = {} }
    }
    val imeVisible = WindowInsets.isImeVisible
    var keyboard by remember(host) { mutableStateOf(imeVisible) }
    // Back hides the keyboard, and a large screen shows it, without asking
    // this page. A terminal that leaves also hides it while the next one
    // shows it, so wait for the last change or the two never stop.
    LaunchedEffect(imeVisible) {
        delay(keyboardSettle)
        keyboard = imeVisible
    }
    BoxWithConstraints(modifier) {
        val large = LocalDensity.current.fontScale >= largeTextScale
        val alertHeight = maxHeight * if (large) largeTextAlertShare else alertShare
        Column {
            TerminalSurface(host, forward, keyboard, { keyboard = true },
                Modifier.weight(1f).background(CoderTheme.colors.surfacePrimary).padding(horizontal = 12.dp))
            if (host.copyRequest != null) CopyQuestion(alertHeight, host::answerCopy)
            TerminalAlerts(host, lifecycle, alertHeight, large, onRestart)
            TerminalKeys(host, imeVisible) { keyboard = !imeVisible }
        }
    }
}

/** TalkBack cannot pinch. It gets a stop of its own above the lines, which a swipe up or down changes. */
@Composable
private fun TextSizeStop(size: Int, onChange: (Float) -> Unit) {
    val name = stringResource(R.string.terminal_text_size)
    Spacer(Modifier.fillMaxWidth().height(1.dp).sliderName(name).semantics {
        stateDescription = size.toString()
        progressBarRangeInfo = ProgressBarRangeInfo(size.toFloat(), terminalTextSizes.first.toFloat()..terminalTextSizes.last.toFloat(),
            steps = terminalTextSizes.count() - 2)
        setProgress {
            onChange(it)
            true
        }
    })
}

@Composable
private fun TerminalSurface(host: TerminalHost, forward: PortForwardHost?, keyboard: Boolean, onTap: () -> Unit, modifier: Modifier) {
    val context = LocalContext.current
    val question = LocalLinkQuestion.current
    val colors = CoderTheme.colors
    val emulator = host.emulator
    val typeface = remember(context) { ResourcesCompat.getFont(context, R.font.geist_mono_regular) ?: Typeface.MONOSPACE }
    val focus = remember { FocusRequester() }
    val shortcuts = LocalShortcutHandlers.current
    var selection by remember(emulator) { mutableStateOf<SelectionController?>(null) }
    val textSize = remember(context) { TerminalTextSize.of(context) }
    val density = LocalDensity.current
    val size = textSize.dp(density.fontScale)
    val configuration = LocalViewConfiguration.current
    var pinches by remember { mutableIntStateOf(0) }
    // A new object ends the gesture that the first finger began in the emulator, or it would select text.
    val touch = remember(configuration, pinches) { object : ViewConfiguration by configuration {} }
    val pinch = remember(host, emulator, density) {
        object : PinchListener {
            private var wanted = 0f
            override fun start(): Boolean {
                if (selection?.isSelectionActive == true) return false
                wanted = textSize.dp(density.fontScale)
                host.holdSize(true)
                pinches++
                return true
            }
            override fun zoom(factor: Float) {
                wanted *= factor
                textSize.choose(wanted, density.fontScale)
            }
            override fun end() = host.holdSize(false)
        }
    }
    fun paste() {
        context.clipboardText()?.let { emulator.pasteText(pasteableText(it)) }
    }
    LaunchedEffect(emulator, colors) {
        emulator.applyColorScheme(ansiPalette, colors.contentPrimary.toArgb(), colors.surfacePrimary.toArgb())
    }
    key(emulator) {
        // Before the terminal, so that it goes after it.
        DisposableEffect(emulator) {
            val hide = host.show()
            onDispose(hide)
        }
        Box(modifier.fillMaxWidth()) {
            CompositionLocalProvider(LocalViewConfiguration provides touch) {
                Terminal(
                    emulator,
                    Modifier.fillMaxSize().onFocusChanged { shortcuts.inTerminal = it.hasFocus },
                    typeface = typeface,
                    initialFontSize = with(density) { size.dp.toSp() },
                    backgroundColor = colors.surfacePrimary,
                    foregroundColor = colors.contentPrimary,
                    keyboardEnabled = true,
                    showSoftKeyboard = keyboard,
                    focusRequester = focus,
                    modifierManager = host.modifiers,
                    onTerminalTap = onTap,
                    onSelectionControllerAvailable = { selection = it },
                    onHyperlinkClick = { text ->
                        terminalLink(text, forward)?.let { url ->
                            val urls = emulator.getUrls(UrlScanScope.ScreenAndScrollback)
                            if (opensTerminalLinkDirectly(text, urls)) context.openWebLink(url) else question?.url = url
                        }
                    },
                    onPasteRequest = ::paste,
                    // The terminal gets every Ctrl key, so Shift makes Ctrl+C and Ctrl+V
                    // the clipboard's, as in desktop terminals, and the rest the app's.
                    onInterceptKey = { event ->
                        val app = if (event.isShiftPressed) event.nativeKeyEvent.let { KeyShortcut.of(it.keyCode, it.metaState) } else null
                        if (app != null) {
                            if (event.type == KeyEventType.KeyDown && event.nativeKeyEvent.repeatCount == 0) shortcuts.handle(app)
                            return@Terminal true
                        }
                        val shortcut = event.isCtrlPressed && event.isShiftPressed && (event.key == Key.C || event.key == Key.V)
                        if (shortcut && event.type == KeyEventType.KeyDown) {
                            if (event.key == Key.V) paste()
                            else selection?.takeIf { it.isSelectionActive }?.let {
                                context.copyTerminalText(it.copySelection())
                                it.clearSelection()
                            }
                        }
                        shortcut
                    },
                )
            }
            PinchLayer(pinch, Modifier.matchParentSize())
            if (touchExplorationEnabled()) TextSizeStop(size.roundToInt()) { textSize.choose(it, density.fontScale) }
        }
        LaunchedEffect(emulator) { focus.requestFocus() }
        DisposableEffect(shortcuts) { onDispose { shortcuts.inTerminal = false } }
    }
}

private fun Context.copyTerminalText(text: String) {
    getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(null, text))
}

// Programs take pasted lines as text until an escape sequence ends the paste.
// One inside the clipboard would end it early and run the lines after it.
internal fun pasteableText(text: String) = text.replace('\u001b', '\u241b').replace('\u009b', '\u241b')

internal fun Context.clipboardText(): String? {
    val clip = getSystemService(ClipboardManager::class.java).primaryClip ?: return null
    if (clip.itemCount == 0) return null
    return clip.getItemAt(0).coerceToText(this)?.toString()?.takeIf { it.isNotEmpty() }
}

@Composable
private fun TerminalAlerts(host: TerminalHost, lifecycle: String?, maxHeight: Dp, large: Boolean, onRestart: () -> Unit) {
    // The web's refresh reloads the page, which brings a dismissed alert back.
    var dismissed by remember(host.emulator) { mutableStateOf<TerminalAlert?>(null) }
    var previous by remember(host.emulator) { mutableStateOf(lifecycle) }
    var loaded by remember(host.emulator) { mutableStateOf(false) }
    LaunchedEffect(host.emulator, lifecycle) {
        if (lifecycle == previous) return@LaunchedEffect
        loaded = previous == "starting" && lifecycle == "ready"
        previous = lifecycle
    }
    val alert = terminalAlert(host.status, lifecycle, loaded)?.takeIf { it != dismissed } ?: return
    key(alert) { TerminalAlertRow(alert, maxHeight, large, if (alert is TerminalAlert.Exited) onRestart else host::refresh) { dismissed = alert } }
}

// A row and not a dialog, so that a program cannot put a button under a finger
// that is typing.
@Composable
private fun CopyQuestion(maxHeight: Dp, onAnswer: (Boolean) -> Unit) {
    val colors = CoderTheme.colors
    HorizontalDivider(color = colors.borderDefault)
    Column(Modifier.fillMaxWidth().background(colors.surfaceSecondary).heightIn(max = maxHeight)
        .semantics { liveRegion = LiveRegionMode.Polite }.padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.terminal_copy_question),
            Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()), style = CoderTheme.type.bodySmall)
        FlowRow(Modifier.align(Alignment.End), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
            for (allowed in listOf(false, true)) {
                Surface(onClick = { onAnswer(allowed) }, shape = CircleShape, color = colors.surfaceSecondary,
                    border = BorderStroke(1.dp, colors.borderSecondary)) {
                    Box(Modifier.heightIn(min = 32.dp).padding(horizontal = 12.dp), contentAlignment = Alignment.Center) {
                        Text(stringResource(if (allowed) R.string.terminal_copy_allow else R.string.terminal_copy_deny),
                            style = CoderTheme.type.bodySmall)
                    }
                }
            }
        }
    }
}

// Where a message that wraps would get too little width beside the action, the
// action goes under the text. With large text the icon goes above it too
// (DECISIONS P30).
@Composable
private fun TerminalAlertRow(alert: TerminalAlert, maxHeight: Dp, large: Boolean, onAction: () -> Unit, onDismiss: () -> Unit) {
    val colors = CoderTheme.colors
    val style = CoderTheme.type.bodySmall
    val (icon, tint) = when (alert) {
        is TerminalAlert.Exited -> when (alert.code) {
            null -> R.drawable.ic_info to colors.contentLink
            0 -> R.drawable.ic_check to colors.contentSuccess
            else -> R.drawable.ic_octagon_alert to colors.contentDestructive
        }
        TerminalAlert.Disconnected, TerminalAlert.Starting -> R.drawable.ic_info to colors.contentLink
        TerminalAlert.StartError -> R.drawable.ic_error to colors.contentWarning
        TerminalAlert.Loaded -> R.drawable.ic_check to colors.contentSuccess
    }
    val source = when (alert) {
        is TerminalAlert.Exited -> alert.code?.let { stringResource(R.string.terminal_exited_code, it) }
            ?: stringResource(R.string.terminal_exited)
        TerminalAlert.Disconnected -> stringResource(R.string.terminal_disconnected)
        TerminalAlert.StartError -> stringResource(R.string.terminal_start_error)
        TerminalAlert.Starting -> stringResource(R.string.terminal_starting)
        TerminalAlert.Loaded -> stringResource(R.string.terminal_loaded)
    }
    val message = remember(source, colors) {
        AnnotatedString.fromHtml(source, TextLinkStyles(SpanStyle(color = colors.contentLink)))
    }
    val restart = alert is TerminalAlert.Exited
    val actionLabel = stringResource(if (restart) R.string.terminal_restart else R.string.terminal_refresh)
    val action = @Composable {
        Surface(onClick = onAction, shape = CircleShape, color = colors.surfaceSecondary,
            border = BorderStroke(1.dp, colors.borderSecondary)) {
            Row(Modifier.heightIn(min = 32.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Icon(painterResource(R.drawable.ic_git_refresh), null, Modifier.size(16.dp))
                Text(actionLabel, style = style, maxLines = 1)
            }
        }
    }
    val dismiss = @Composable {
        if (alert.dismissible) IconButton(onClick = onDismiss, Modifier.size(32.dp)) {
            Icon(painterResource(R.drawable.ic_queue_remove), stringResource(R.string.terminal_dismiss), Modifier.size(18.dp),
                tint = colors.contentSecondary)
        }
    }
    val text = @Composable { Text(message, style = style) }
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val messageWidth = remember(message, density) { with(density) { measurer.measure(message, style).size.width.toDp() } }
    val actionWidth = remember(actionLabel, density) {
        with(density) { measurer.measure(actionLabel, style).size.width.toDp() } + 46.dp
    }
    HorizontalDivider(color = colors.borderDefault)
    BoxWithConstraints(Modifier.fillMaxWidth().background(colors.surfaceSecondary).heightIn(max = maxHeight)
        .semantics { liveRegion = LiveRegionMode.Polite }.padding(horizontal = 16.dp, vertical = 8.dp)) {
        val beside = maxWidth - 32.dp - actionWidth - 12.dp - if (alert.dismissible) 44.dp else 0.dp
        if (!large && (messageWidth <= beside || beside >= alertTextWidth)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(painterResource(icon), null, Modifier.size(20.dp), tint = tint)
                Box(Modifier.weight(1f).verticalScroll(rememberScrollState())) { text() }
                action()
                dismiss()
            }
        } else if (!large) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Icon(painterResource(icon), null, Modifier.size(20.dp), tint = tint)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) { text() }
                    action()
                }
                dismiss()
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically) {
                    Icon(painterResource(icon), null, Modifier.size(24.dp), tint = tint)
                    dismiss()
                }
                Box(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) { text() }
                action()
            }
        }
    }
}

@Composable
private fun TerminalKeys(host: TerminalHost, imeVisible: Boolean, onKeyboard: () -> Unit) {
    HorizontalDivider(color = CoderTheme.colors.borderDefault)
    // The 48 dp touch targets already keep the 40 dp keys apart.
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState())) {
            for (key in TerminalKey.entries) {
                val active = key == TerminalKey.Control && host.control
                KeyButton(stringResource(key.label), onClick = { host.press(key) },
                    active = if (key == TerminalKey.Control) active else null) {
                    key.icon?.let { Icon(painterResource(it), null, Modifier.size(18.dp)) }
                        ?: Text(key.cap, style = CoderTheme.type.code)
                }
            }
        }
        KeyButton(stringResource(if (imeVisible) R.string.terminal_keyboard_hide else R.string.terminal_keyboard_show), onKeyboard) {
            Icon(painterResource(if (imeVisible) R.drawable.ic_keyboard_hide else R.drawable.ic_keyboard), null, Modifier.size(22.dp))
        }
    }
}

@Composable
private fun KeyButton(label: String, onClick: () -> Unit, active: Boolean? = null, content: @Composable () -> Unit) {
    val colors = CoderTheme.colors
    val on = active == true
    Surface(onClick, Modifier.semantics {
        contentDescription = label
        active?.let { toggleableState = ToggleableState(it) }
    }, shape = CircleShape, color = if (on) colors.surfaceInvert else colors.surfaceSecondary,
        contentColor = if (on) colors.contentInvert else colors.contentPrimary,
        border = if (on) null else BorderStroke(1.dp, colors.borderSecondary)) {
        Box(Modifier.height(40.dp).widthIn(min = 40.dp).padding(horizontal = 8.dp), contentAlignment = Alignment.Center) { content() }
    }
}

private val TerminalKey.cap get() = when (this) {
    TerminalKey.Escape -> "esc"
    TerminalKey.Tab -> "tab"
    TerminalKey.Control -> "ctrl"
    else -> ""
}

private val TerminalKey.icon get() = when (this) {
    TerminalKey.Up -> R.drawable.ic_key_up
    TerminalKey.Down -> R.drawable.ic_key_down
    TerminalKey.Left -> R.drawable.ic_key_left
    TerminalKey.Right -> R.drawable.ic_key_right
    else -> null
}

private val TerminalKey.label get() = when (this) {
    TerminalKey.Escape -> R.string.terminal_key_escape
    TerminalKey.Tab -> R.string.terminal_key_tab
    TerminalKey.Control -> R.string.terminal_key_control
    TerminalKey.Up -> R.string.terminal_key_up
    TerminalKey.Down -> R.string.terminal_key_down
    TerminalKey.Left -> R.string.terminal_key_left
    TerminalKey.Right -> R.string.terminal_key_right
}

/** Clears the clipboard if it still holds [secret], so that it does not stay there for other apps. */
internal fun Context.forgetCopied(secret: String) {
    if (clipboardText()?.trim() == secret) getSystemService(ClipboardManager::class.java).clearPrimaryClip()
}
