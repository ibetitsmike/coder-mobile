package com.coder.agents.auth

import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.util.LruCache
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.core.content.edit
import androidx.core.net.toUri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.coder.agents.Launcher
import com.coder.agents.R
import com.coder.agents.alerts.AgentAlerts
import com.coder.agents.chats.DeploymentChats
import com.coder.agents.chats.ProjectPins
import com.coder.agents.conversation.ChatDraftStore
import com.coder.agents.conversation.Composer
import com.coder.agents.conversation.ConversationFeed
import com.coder.agents.conversation.PreviewSupport
import com.coder.agents.conversation.optionalRequest
import com.coder.agents.conversation.previewModel
import com.coder.agents.conversation.previewProfileName
import com.coder.agents.conversation.WorkspaceProxy
import com.coder.agents.conversation.UsageFeed
import com.coder.agents.conversation.WorkspaceToolLogs
import com.coder.agents.conversation.NewChat
import com.coder.agents.conversation.ProviderKeyWrites
import com.coder.agents.conversation.SettingsRows
import com.coder.agents.conversation.SkillDirectory
import com.coder.agents.demo.DemoServer
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.ui.PreviewProfiles
import com.coder.agents.workspaces.WorkspaceBuilds
import com.coder.agents.workspaces.WorkspaceController
import com.coder.agents.workspaces.WorkspaceRequests
import com.coder.agents.workspaces.PortProtocolPreference
import com.coder.agents.workspaces.WorkspaceDetailFeed
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import net.openid.appauth.AuthorizationRequest
import net.openid.appauth.AuthorizationResponse
import net.openid.appauth.AuthorizationServiceConfiguration
import net.openid.appauth.ResponseTypeValues
import okio.ByteString.Companion.encodeUtf8

internal const val appLockKey = "lock"
internal const val configuredKey = "configured"

internal fun Context.preferences(account: Account): SharedPreferences =
    getSharedPreferences(account.preferenceKey.encodeUtf8().sha256().hex(), Context.MODE_PRIVATE)

internal enum class Appearance { System, Light, Dark }

internal class SignedIn(
    val session: Session,
    val prefs: SharedPreferences,
    scope: CoroutineScope,
    application: Application,
    val savedDrafts: ChatDraftStore,
    expired: () -> Unit,
) {
    val writes = ProviderKeyWrites()
    var appearance by mutableStateOf(Appearance.entries.firstOrNull { it.name == prefs.getString("theme", null) } ?: Appearance.System)
        private set

    var lockEnabled by mutableStateOf(prefs.getBoolean(appLockKey, false))
        private set

    fun lock(value: Boolean) {
        if (lockEnabled == value) return
        lockEnabled = value
        prefs.edit { putBoolean(appLockKey, value) }
        if (!value) chats.attentionChanges.trySend(Unit)
    }

    fun choose(value: Appearance) {
        appearance = value
        if (session.demo == null) prefs.edit { putString("theme", value.name) }
    }

    private val demoChoices = session.demo?.let { ConcurrentHashMap<String, String>() }
    private val read: (String) -> String? = { if (demoChoices == null) prefs.getString(it, null) else demoChoices[it] }
    private val save: (String, String?) -> Unit = { key, value ->
        if (demoChoices == null) prefs.edit { putString(key, value) }
        else if (value == null) demoChoices.remove(key) else demoChoices[key] = value
    }
    val usage = UsageFeed(session)
    val settingsRows = SettingsRows(session)
    val skills = SkillDirectory(session)
    val newChat = NewChat(session, read, skills, writes, save)
    private val pages = WorkspaceRequests(session.account.origin)
    private val terminalFor: ((String, TerminalTarget) -> TerminalHost)? =
        if (session.demo != null) null else { title, target -> TerminalHost(title, target, session, scope) }
    private var openPreview by mutableStateOf<Boolean?>(null)
    private val previewSupport = if (session.demo != null) null else PreviewSupport(session.account.id, { openPreview == true },
        load = {
            if (openPreview == null) openPreview = optionalRequest {
                val enabled = JSONArray(session.get(session.account.origin.resolve("/api/v2/experiments")!!))
                (0 until enabled.length()).any { enabled.opt(it) == "open-preview" }
            }
        }) { target -> previewModel(session, scope, target, expired) }
    val workspaces = WorkspaceController(session.account.id, WorkspaceBuilds(session.account.origin, send = session::request), scope,
        terminalFor, { pages.choices(session::request) }) { query ->
        pages.feed(query, session::request)
    }
    val workspaceLogs = WorkspaceToolLogs(session, workspaces.builds, expired)
    val alerts = if (session.demo == null) AgentAlerts(application, session, prefs, scope, workspaces, expired) else null
    val chats = DeploymentChats(session, { chat, kind -> alerts?.observe(chat, kind) })
    val pins = ProjectPins(session)
    private val drafts = ConcurrentHashMap<String, Composer>()
    private val proxy = WorkspaceProxy(session)
    val workspaceDetail = WorkspaceDetailFeed(session, workspaces.builds.requests, wildcard = proxy::wildcard,
        protocol = PortProtocolPreference(read, save))
    private val feeds = object : LruCache<String, ConversationFeed>(4) {
        override fun create(key: String) = ConversationFeed(session, key, drafts = drafts, preference = read,
            save = save, proxy = proxy, skillDirectory = skills, savedDrafts = savedDrafts, writes = writes,
            costVisible = chats::showsCost, chatCost = chats::chatCost,
            terminalFor = terminalFor, portProtocol = workspaceDetail.protocol, previewSupport = previewSupport)

        override fun entryRemoved(evicted: Boolean, key: String, oldValue: ConversationFeed, newValue: ConversationFeed?) {
            oldValue.terminals?.disconnect()
            oldValue.previews?.disconnect()
        }
    }

    fun conversation(id: String): ConversationFeed = feeds.get(id)

    fun close() {
        alerts?.close()
        workspaces.cancel()
        writes.cancel()
        feeds.evictAll()
    }
}

internal class SignInModel(application: Application) : AndroidViewModel(application) {
    private val store = CredentialStore(application)
    private val oauth = OAuth()
    val discovery = DeploymentDiscovery()
    var signedIn by mutableStateOf<SignedIn?>(null)
        private set
    // The demo never occupies the saved deployment slot or participates in launcher sync.
    var demo by mutableStateOf<SignedIn?>(null)
        private set
    private val session get() = signedIn?.session
    private val saved = SavedSessions.get(application)
    private val previewProfiles = PreviewProfiles(application)
    val deployments get() = saved.deployments
    var adding by mutableStateOf(false)
        private set
    var loading by mutableStateOf(true)
        private set
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<Int?>(null)
    var reconnectHost: String? = null
        private set
    var signInError by mutableStateOf<Int?>(null)
        private set
    var request by mutableStateOf<AuthorizationRequest?>(null)
        private set
    private var pending: Endpoints? = null
    private var launched: AuthorizationRequest? = null

    init {
        viewModelScope.launch {
            try {
                val accounts = saved.load()
                previewProfiles.keepOnly(accounts.previewNames())
                accounts.active?.let { attach(it) }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = R.string.sign_in_again
            } finally {
                loading = false
            }
            // A background check can end an account that is not open. The open one
            // clears its previews after they close, in forgetActive().
            launch {
                var known = emptySet<String>()
                snapshotFlow { deployments.previewNames() }.collect { names ->
                    val open = session?.account?.let { previewProfileName(it.origin, it.id) }
                    (known - names).filter { it != open }.forEach(previewProfiles::clear)
                    known = names
                }
            }
            launch {
                snapshotFlow { session?.takeUnless { busy || it.account === deployments.active } }
                    .collect { if (it != null) expired(it) }
            }
            snapshotFlow { signedIn?.takeUnless { busy || it.lockEnabled } }.collectLatest { active ->
                try {
                    Launcher.sync(application, active)
                } catch (_: SessionExpired) {
                    active?.let { expired(it.session) }
                }
            }
        }
    }

    private fun Deployments.previewNames() = accounts.map { previewProfileName(it.origin, it.id) }.toSet()

    private suspend fun attach(account: Account) {
        val prefs = getApplication<Application>().preferences(account)
        val current = saved.session(account)
        val draftKey = "drafts:${account.preferenceKey}:${account.clientId}"
        val drafts = ChatDraftStore({ store.read(draftKey) }, { store.write(draftKey, it) })
        signedIn = SignedIn(current, prefs, viewModelScope, getApplication(), drafts) { expired(current) }
    }

    private fun closeActive() {
        signedIn?.savedDrafts?.let { drafts -> viewModelScope.launch { runCatching { drafts.clear() } } }
        signedIn?.close()
        signedIn = null
    }

    // Sign out and expiry end the account's preview sessions too. Switching to
    // another deployment keeps them (DECISIONS P29).
    private fun forgetActive() {
        val account = session?.account
        closeActive()
        if (account != null) previewProfiles.clear(previewProfileName(account.origin, account.id))
    }

    fun addDeployment(value: Boolean, initialHost: String? = null) {
        if (busy) return
        resetSignInRecovery()
        reconnectHost = initialHost
        adding = value
    }

    fun select(account: Account, onFailure: () -> Unit = {}) {
        if (busy || account !in deployments.others) return onFailure()
        busy = true
        viewModelScope.launch {
            try {
                activate(account, existing = true)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                onFailure()
                error = R.string.sign_in_failed
            } finally {
                busy = false
            }
        }
    }

    private suspend fun activate(account: Account, existing: Boolean) {
        session?.let { saved.detach(it) }
        closeActive()
        try {
            saved.select(account, existing)
        } catch (e: Exception) {
            deployments.active?.let { attach(it) }
            throw e
        }
        resetSignInRecovery()
        adding = false
        attach(account)
    }

    fun resetSignInRecovery() {
        reconnectHost = null
        signInError = null
    }

    fun begin(endpoints: Endpoints) {
        if (busy || session != null && !adding) return
        if (session?.account?.origin == endpoints.origin) {
            addDeployment(false)
            return
        }
        deployments.others.firstOrNull { it.origin == endpoints.origin }?.let {
            select(it)
            return
        }
        busy = true
        resetSignInRecovery()
        viewModelScope.launch {
            try {
                val key = "registration:${endpoints.origin}"
                val saved = store.read(key)
                val client = oauth.register(endpoints, saved)
                if (client !== saved) store.write(key, client)
                val configuration = AuthorizationServiceConfiguration(
                    endpoints.authorization.toString().toUri(), endpoints.token.toString().toUri(),
                )
                pending = endpoints
                request = AuthorizationRequest.Builder(configuration, client.getString("client_id"),
                    ResponseTypeValues.CODE, callbackUri.toUri())
                    .setScope("coder:all").setNonce(null).build()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                fail(R.string.sign_in_failed)
            }
        }
    }

    fun takeRequest(): AuthorizationRequest? {
        launched = request ?: return null
        request = null
        return launched
    }

    fun fail(message: Int) {
        request = null
        launched = null
        pending = null
        busy = false
        signInError = message
    }

    fun finish(data: Intent?) {
        val original = launched ?: run {
            if (!busy) signInError = R.string.sign_in_again
            return
        }
        val endpoints = pending ?: return
        launched = null
        pending = null
        val response = data?.let { runCatching { AuthorizationResponse.fromIntent(it) }.getOrNull() }
        val code = response?.authorizationCode
        val verifier = original.codeVerifier
        if (data?.data?.buildUpon()?.clearQuery()?.build() != callbackUri.toUri() ||
            response?.state != original.state || code.isNullOrBlank() || verifier.isNullOrBlank()
        ) return fail(R.string.sign_in_cancelled)
        viewModelScope.launch {
            try {
                val account = oauth.exchange(endpoints, original.clientId, code, verifier)
                try {
                    activate(account, existing = false)
                } catch (e: Exception) {
                    runCatching { oauth.revoke(account.revokeUrl, account.clientId, account.tokens.refresh) }
                    throw e
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                signInError = R.string.sign_in_failed
            } finally {
                busy = false
            }
        }
    }

    fun tryDemo() {
        if (busy || loading || adding || signedIn != null || demo != null) return
        val app = getApplication<Application>()
        busy = true
        viewModelScope.launch {
            try {
                val server = withContext(Dispatchers.IO) {
                    DemoServer { name -> app.assets.open("demo/$name.json").bufferedReader().use { it.readText() } }
                }
                if (signedIn != null || adding) {
                    server.close()
                    return@launch
                }
                val current = server.session()
                demo = SignedIn(current, app.preferences(current.account), viewModelScope, app,
                    ChatDraftStore({ null }, {}), ::exitDemo)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = R.string.demo_unavailable
            } finally {
                busy = false
            }
        }
    }

    fun exitDemo() {
        demo?.close()
        demo?.session?.demo?.close()
        demo = null
    }

    override fun onCleared() {
        exitDemo()
        signedIn?.close()
    }

    fun signOut() {
        val current = session ?: return
        if (busy) return
        busy = true
        signedIn?.alerts?.background?.disable()
        forgetActive()
        viewModelScope.launch {
            try {
                current.signOut()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                runCatching { saved.remove(current.account) }
                error = R.string.revoke_failed
            } finally {
                signedIn = null
                busy = false
            }
        }
    }

    fun expired(current: Session) {
        if (current === session && !busy) {
            forgetActive()
            adding = false
            reconnectHost = current.account.host
            signInError = R.string.sign_in_again
        }
    }
}
