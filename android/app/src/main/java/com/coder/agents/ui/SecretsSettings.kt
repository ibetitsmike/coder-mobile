package com.coder.agents.ui

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.view.View
import android.view.Window
import android.view.WindowManager
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.SignedIn
import com.coder.agents.auth.HttpFailure
import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.conversation.Organization
import com.coder.agents.conversation.ProviderKeyRow
import com.coder.agents.conversation.ProviderKeyStatus
import com.coder.agents.conversation.decodeProviderKeys
import com.coder.agents.conversation.memberOrganizations
import com.coder.agents.conversation.optionalRequest
import com.coder.agents.conversation.providerKeyModels
import com.coder.agents.conversation.providerKeys
import com.coder.agents.conversation.removeProviderKey
import com.coder.agents.conversation.saveProviderKey
import com.coder.agents.ui.theme.CoderTheme
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONException

// "Secrets (API keys)" (handoff/docs/06 section 9.6). One card per provider;
// a write refetches the key list and every organization's model list
// (AgentSettingsAPIKeysPageView.tsx:89-149).
internal class SecretsState(
    private val session: Session,
    private val writes: CoroutineScope,
    private val text: (Int) -> String,
    private val onChanged: (() -> Unit)? = null,
    private val onExpired: (() -> Unit)? = null,
) {
    var keys by mutableStateOf<List<ProviderKeyRow>?>(null)
        private set
    var keysFailed by mutableStateOf(false)
        private set
    var organizations by mutableStateOf<List<Organization>>(emptyList())
        private set
    private val catalogs = mutableStateMapOf<String, Pair<ModelCatalog?, Boolean>>()
    val drafts = mutableStateMapOf<String, String>()
    private val busy = mutableStateMapOf<String, Boolean>()
    private val errors = mutableStateMapOf<String, String?>()
    var toast by mutableStateOf<String?>(null)
        private set
    private val loading = Mutex()
    private val origin = session.account.origin

    // The models chips wait for every organization's model list
    // (useOrganizationChatModels.ts). An organization with no entry is loading.
    val isModelsLoading: Boolean
        get() = keys.orEmpty().isNotEmpty() && organizations.any { !catalogs.containsKey(it.id) }
    val areModelsUnavailable: Boolean
        get() = catalogs.values.any { it.second }

    fun draft(providerId: String) = drafts[providerId].orEmpty()

    fun busy(providerId: String) = busy[providerId] == true

    fun error(providerId: String) = errors[providerId]

    fun canSave(row: ProviderKeyRow) = row.byokEnabled && !busy(row.providerId) && draft(row.providerId).trim().isNotEmpty()

    fun canRemove(row: ProviderKeyRow) = row.hasUserKey && !busy(row.providerId)

    fun enabledModels(row: ProviderKeyRow): List<ChatModel> = organizations
        .flatMap { catalogs[it.id]?.first?.options.orEmpty() }
        .filter { it.providerId == row.providerId }

    // The web refetches the key list and all model lists after a write
    // (queries/chats.ts:2954-2978), so every refresh reloads both.
    fun refresh() {
        writes.launch {
            loading.withLock {
                try {
                    val rows = optionalRequest { decodeProviderKeys(session.get(origin.providerKeys())) }
                    if (rows == null) keysFailed = true else {
                        keys = rows
                        keysFailed = false
                    }
                    if (keysFailed) return@withLock
                    if (organizations.isEmpty()) {
                        organizations = optionalRequest { session.memberOrganizations() }.orEmpty()
                    }
                    catalogs.clear()
                    for (result in session.providerKeyModels(organizations)) {
                        // A failed organization reports unavailable while the
                        // others keep their chips (useOrganizationChatModels.ts).
                        catalogs[result.organization.id] = Pair(result.catalog, result.catalog == null)
                    }
                } catch (_: SessionExpired) {
                    onExpired?.invoke()
                }
            }
        }
    }

    fun save(providerId: String) {
        val row = keys?.find { it.providerId == providerId } ?: return
        val apiKey = draft(providerId).trim()
        if (!row.byokEnabled || apiKey.isEmpty() || busy(providerId)) return
        busy[providerId] = true
        errors[providerId] = null
        writes.launch {
            try {
                session.request(origin.saveProviderKey(providerId, apiKey))
                done(providerId, text(R.string.secrets_saved))
            } catch (failure: HttpFailure) {
                fail(providerId, failure, R.string.secrets_save_failed)
            } catch (_: SessionExpired) {
                if (onExpired != null) onExpired() else fail(providerId, null, R.string.secrets_save_failed)
            } catch (_: IOException) {
                fail(providerId, null, R.string.secrets_save_failed)
            } catch (_: JSONException) {
                fail(providerId, null, R.string.secrets_save_failed)
            } finally {
                busy[providerId] = false
            }
        }
    }

    fun remove(providerId: String) {
        val row = keys?.find { it.providerId == providerId } ?: return
        if (!row.hasUserKey || busy(providerId)) return
        busy[providerId] = true
        errors[providerId] = null
        writes.launch {
            try {
                session.request(origin.removeProviderKey(providerId))
                done(providerId, text(R.string.secrets_removed))
            } catch (failure: HttpFailure) {
                fail(providerId, failure, R.string.secrets_remove_failed)
            } catch (_: SessionExpired) {
                if (onExpired != null) onExpired() else fail(providerId, null, R.string.secrets_remove_failed)
            } catch (_: IOException) {
                fail(providerId, null, R.string.secrets_remove_failed)
            } catch (_: JSONException) {
                fail(providerId, null, R.string.secrets_remove_failed)
            } finally {
                busy[providerId] = false
            }
        }
    }

    private suspend fun done(providerId: String, message: String) {
        drafts.remove(providerId)
        errors[providerId] = null
        toast = message
        refresh()
        onChanged?.invoke()
    }

    private fun fail(providerId: String, failure: HttpFailure?, fallback: Int) {
        errors[providerId] = failure?.apiMessage ?: text(fallback)
    }

    // The key lives only in the open page's memory: leaving the page, saving
    // or removing, or switching accounts drops it.
    fun consumeToast() {
        toast = null
    }

    fun clearSecrets() {
        drafts.clear()
        errors.clear()
    }
}

@Composable
internal fun SecretsSettings(account: SignedIn, onExpired: () -> Unit, onBack: () -> Unit) {
    SecretsPage(account.session, account.writes, { onExpired() }, onBack, onChanged = { account.newChat.stale = true })
}

@Composable
internal fun SecretsPage(
    session: Session,
    writes: CoroutineScope,
    onExpired: (() -> Unit)?,
    onBack: () -> Unit,
    onChanged: (() -> Unit)?,
) {
    SecureWindow()
    val context = LocalContext.current
    // Lint forbids context.getString inside a captured lambda, so resolve
    // the write toasts and failure fallbacks in composition instead.
    val strings = mapOf(
        R.string.secrets_saved to stringResource(R.string.secrets_saved),
        R.string.secrets_removed to stringResource(R.string.secrets_removed),
        R.string.secrets_save_failed to stringResource(R.string.secrets_save_failed),
        R.string.secrets_remove_failed to stringResource(R.string.secrets_remove_failed),
    )
    val state = remember(session, strings) {
        SecretsState(session, writes, strings::getValue, onChanged, onExpired)
    }
    DisposableEffect(state) {
        state.refresh()
        onDispose { state.clearSecrets() }
    }
    val toast = state.toast
    LaunchedEffect(toast) {
        if (toast != null) {
            android.widget.Toast.makeText(context, toast, android.widget.Toast.LENGTH_LONG).show()
            state.consumeToast()
        }
    }
    SettingsPage(R.string.secrets_title, onBack) {
        Text(stringResource(R.string.secrets_description), style = CoderTheme.type.bodySmall,
            color = CoderTheme.colors.contentSecondary)
        val rows = state.keys
        when {
            state.keysFailed -> SettingsLoadError { state.refresh() }
            rows == null -> CoderSpinner()
            rows.isEmpty() -> {
                Text(stringResource(R.string.secrets_empty_title), style = CoderTheme.type.listTitle)
                Text(stringResource(R.string.secrets_empty_help), style = CoderTheme.type.bodySmall,
                    color = CoderTheme.colors.contentSecondary)
            }
            else -> for (row in rows) ProviderPanel(state, row)
        }
    }
}

// The composer and new chat open this page as a dialog; back closes it and the
// conversation underneath keeps its draft (ui/GitFileView.kt).
@Composable
internal fun SecretsDialog(
    session: Session,
    writes: CoroutineScope,
    onBack: () -> Unit,
    onChanged: (() -> Unit)? = null,
) {
    Dialog(onDismissRequest = onBack,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Surface(Modifier.fillMaxSize(), color = CoderTheme.colors.surfacePrimary) {
            SecretsPage(session, writes, onExpired = null, onBack = onBack, onChanged = onChanged)
        }
    }
}

@Composable
private fun ProviderPanel(state: SecretsState, row: ProviderKeyRow) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    var removing by remember(row.providerId) { mutableStateOf(false) }
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp), color = colors.surfaceSecondary) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(row.title, style = type.listTitle)
                    row.noteRes?.let { Text(stringResource(it), style = type.bodySmall, color = colors.contentSecondary) }
                }
                KeyBadge(row.status)
            }
            KeyField(state, row)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { state.save(row.providerId) }, enabled = state.canSave(row)) {
                    Text(stringResource(R.string.secrets_save))
                }
                if (row.hasUserKey) TextButton(onClick = { removing = true }, enabled = state.canRemove(row)) {
                    Text(stringResource(R.string.secrets_remove), color = colors.contentDestructive)
                }
                if (state.busy(row.providerId)) CoderSpinner(size = 16.dp)
            }
            state.error(row.providerId)?.let { Text(it, style = type.bodySmall, color = colors.contentDestructive) }
            ModelsRow(state, row)
        }
    }
    if (removing) SecretsRemoveDialog(row, state.busy(row.providerId), onConfirm = {
        removing = false
        state.remove(row.providerId)
    }, onDismiss = { removing = false })
}

@Composable
internal fun SecretsRemoveDialog(row: ProviderKeyRow, busy: Boolean, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(stringResource(R.string.secrets_confirm_title)) },
        // The message depends on whether a shared deployment key remains
        // (AgentSettingsAPIKeysPageView.tsx:147-149).
        text = {
            Text(stringResource(if (row.hasCentralKey) R.string.secrets_confirm_shared else R.string.secrets_confirm_personal))
        },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(stringResource(R.string.secrets_remove), color = CoderTheme.colors.contentDestructive)
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(android.R.string.cancel)) } },
    )
}

@Composable
private fun KeyField(state: SecretsState, row: ProviderKeyRow) {
    val colors = CoderTheme.colors
    val draft = state.draft(row.providerId)
    val label = stringResource(R.string.secrets_field)
    Text(label, Modifier.clearAndSetSemantics {}, style = CoderTheme.type.label, color = colors.contentSecondary)
    OutlinedTextField(
        value = draft,
        onValueChange = { state.drafts[row.providerId] = it },
        // The saved key never returns to the client; the bullets are only a
        // placeholder (AgentSettingsAPIKeysPageView.tsx:22).
        placeholder = {
            Text(stringResource(if (row.hasUserKey && draft.isEmpty()) R.string.secrets_saved_placeholder
            else R.string.secrets_field_placeholder))
        },
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
        shape = RoundedCornerShape(12.dp),
        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl,
            focusedBorderColor = colors.contentLink),
        enabled = row.byokEnabled && !state.busy(row.providerId), singleLine = true,
        modifier = Modifier.fillMaxWidth().semantics { contentDescription = label },
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ModelsRow(state: SecretsState, row: ProviderKeyRow) {
    val colors = CoderTheme.colors
    val type = CoderTheme.type
    Text(stringResource(R.string.secrets_models), style = type.label, color = colors.contentSecondary)
    val models = state.enabledModels(row)
    when {
        state.isModelsLoading -> Row(verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            CoderSpinner(size = 14.dp, label = stringResource(R.string.secrets_models_loading))
            Text(stringResource(R.string.secrets_models_loading), style = type.bodySmall, color = colors.contentSecondary)
        }
        models.isEmpty() -> Text(
            stringResource(if (state.areModelsUnavailable) R.string.secrets_models_unavailable else R.string.secrets_models_none),
            style = type.bodySmall, color = colors.contentSecondary)
        else -> FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (model in models) Surface(shape = RoundedCornerShape(10.dp), color = colors.surfaceTertiary) {
                Text(model.label, Modifier.padding(horizontal = 8.dp, vertical = 3.dp), style = type.caption,
                    color = colors.contentSecondary)
            }
        }
    }
}

@Composable
private fun KeyBadge(status: ProviderKeyStatus) {
    val colors = CoderTheme.colors
    val shape = RoundedCornerShape(6.dp)
    val (content, surface, border) = when (status) {
        ProviderKeyStatus.Disabled, ProviderKeyStatus.Shared ->
            Triple(colors.contentSecondary, colors.surfaceTertiary, colors.borderDefault)
        ProviderKeyStatus.Saved -> Triple(colors.badgeGreenContent, colors.badgeGreenSurface, colors.badgeGreenBorder)
        ProviderKeyStatus.None -> Triple(colors.contentWarning, colors.badgeOrangeSurface, colors.badgeOrangeBorder)
    }
    Text(stringResource(when (status) {
        ProviderKeyStatus.Disabled -> R.string.secrets_status_disabled
        ProviderKeyStatus.Saved -> R.string.secrets_status_saved
        ProviderKeyStatus.Shared -> R.string.secrets_status_shared
        ProviderKeyStatus.None -> R.string.secrets_status_none
    }), Modifier.background(surface, shape).border(1.dp, border, shape).padding(horizontal = 8.dp, vertical = 2.dp),
        style = CoderTheme.type.caption, color = content)
}

// FLAG_SECURE covers the page's window and, inside a dialog, the dialog's
// window too. A per-window refcount keeps the flag while two owners overlap
// and removes it when the last one leaves.
private object SecureFlags {
    private val counts = mutableMapOf<Window, AtomicInteger>()

    fun acquire(window: Window) {
        val count = counts.getOrPut(window) { AtomicInteger() }
        if (count.incrementAndGet() == 1) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    fun release(window: Window) {
        val count = counts[window] ?: return
        if (count.decrementAndGet() == 0) {
            counts.remove(window)
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }
}

private tailrec fun Context.window(): Window = when (this) {
    is Activity -> window
    is ContextWrapper -> baseContext.window()
    else -> throw IllegalStateException("Secrets needs an activity window")
}

@Composable
private fun SecureWindow() {
    val view = LocalView.current
    DisposableEffect(view) {
        val dialog = (view.parent as? DialogWindowProvider)?.window
        val activity = view.context.window()
        val autofill = view.importantForAutofill
        view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        SecureFlags.acquire(activity)
        if (dialog != null && dialog !== activity) SecureFlags.acquire(dialog)
        onDispose {
            view.importantForAutofill = autofill
            SecureFlags.release(activity)
            if (dialog != null && dialog !== activity) SecureFlags.release(dialog)
        }
    }
}
