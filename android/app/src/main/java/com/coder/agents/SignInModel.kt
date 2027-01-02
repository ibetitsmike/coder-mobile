package com.coder.agents

import android.app.Application
import android.content.Intent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.core.net.toUri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.coder.agents.auth.Account
import com.coder.agents.auth.CredentialStore
import com.coder.agents.auth.DeploymentDiscovery
import com.coder.agents.auth.Deployments
import com.coder.agents.auth.deploymentOrigin
import com.coder.agents.auth.Endpoints
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.RecentDeployments
import com.coder.agents.auth.SavedCopies
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.Session
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.StartGuard
import com.coder.agents.auth.cleanupOldAccountFiles
import com.coder.agents.auth.callbackUri
import com.coder.agents.auth.draftsKey
import com.coder.agents.auth.deploymentUnreachable
import com.coder.agents.auth.registrationKey
import com.coder.agents.auth.preferences
import com.coder.agents.auth.sessionToken
import com.coder.agents.conversation.ChatDraftStore
import com.coder.agents.conversation.DraftStores
import com.coder.agents.conversation.previewProfileName
import com.coder.agents.conversation.RunningUploads
import com.coder.agents.demo.DemoServer
import com.coder.agents.ui.PreviewProfiles
import com.coder.agents.ui.forgetCopied
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.launch
import net.openid.appauth.AuthorizationRequest
import net.openid.appauth.AuthorizationResponse
import net.openid.appauth.AuthorizationServiceConfiguration
import net.openid.appauth.ResponseTypeValues

internal enum class Appearance { System, Light, Dark }

internal enum class SelectionDecision { NothingToDo, Refused, Switch }

internal fun selectionDecision(
    busy: Boolean,
    openAccount: Account?,
    account: Account,
    choices: Deployments,
): SelectionDecision = when {
    !busy && openAccount === account -> SelectionDecision.NothingToDo
    busy || account !in choices.others -> SelectionDecision.Refused
    else -> SelectionDecision.Switch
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
    private var removing by mutableStateOf(emptyList<Account>())
    /** The saved deployments without those that are being removed, which can wait for a token refresh. */
    val choices get() = Deployments(deployments.active, deployments.others - removing)
    var adding by mutableStateOf(false)
        private set
    var loading by mutableStateOf(true)
        private set
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<Int?>(null)
    private val recentStore = RecentDeployments(application)
    private val startGuard = StartGuard(application)
    var recents by mutableStateOf(emptyList<Pair<String, Long>>())
        private set
    var reconnectHost: String? = null
        private set
    /** The deployment whose session ended while it was open, until the user chooses what to do. */
    var endedHost by mutableStateOf<String?>(null)
        private set
    var heldAccount by mutableStateOf<Account?>(null)
        private set
    var signInError by mutableStateOf<Int?>(null)
        private set
    var request by mutableStateOf<AuthorizationRequest?>(null)
        private set
    private var pending: Endpoints? = null
    private var launched: AuthorizationRequest? = null

    init {
        RunningUploads.onBegin = { scheduleUploadJob(application) }
        viewModelScope.launch {
            withContext(Dispatchers.IO) { discardOldShares(application) }
            try {
                val accounts = saved.load()
                val recentOrigins = withContext(Dispatchers.IO) {
                    recentStore.all.mapNotNull { (host) -> deploymentOrigin(host) }
                }
                cleanupOldAccountFiles(application, accounts, recentOrigins)
                SavedCopies.cleanup(application, accounts.accounts)
                previewProfiles.keepOnly(accounts.previewNames())
                accounts.active?.let { account ->
                    if (startGuard.holds()) heldAccount = account
                    else startAccount(account)
                }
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
            launch {
                snapshotFlow { busy to signedIn?.takeUnless { it.lockEnabled }?.session?.account?.windowKey }.collect { (busy, account) ->
                    if (!busy) ShareTargets(application).keepOnly(account)
                }
            }
            launch {
                snapshotFlow { deployments.accounts.map { it.windowKey }.toSet() }.collectLatest { accounts ->
                    ShareTargets(application).enable(accounts)
                }
            }
            snapshotFlow { signedIn?.takeUnless { busy || it.lockEnabled } }.collectLatest { active ->
                Launcher.sync(application, active)
            }
        }
    }

    private fun Deployments.previewNames() = accounts.map { previewProfileName(it.origin, it.id) }.toSet()

    fun openHeld() {
        if (loading) return
        val account = heldAccount ?: return
        loading = true
        heldAccount = null
        startGuard.release()
        viewModelScope.launch {
            try {
                startAccount(account)
            } finally {
                loading = false
            }
        }
    }

    fun signOutHeld() {
        val account = heldAccount ?: return
        if (busy) return
        heldAccount = null
        startGuard.release()
        removeAccount(account)
    }

    private suspend fun attach(account: Account) {
        val prefs = getApplication<Application>().preferences(account)
        val current = saved.session(account)
        signedIn = SignedIn(current, prefs, viewModelScope, getApplication(), DraftStores.get(getApplication()).of(draftsKey(account)))
    }

    private suspend fun startAccount(account: Account) {
        try {
            startGuard.opening()
            attach(account)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            error = R.string.sign_in_again
        }
    }

    private fun closeActive() {
        signedIn?.close()
        signedIn = null
    }

    // Sign out and expiry end the account's preview sessions too. Switching to
    // another deployment keeps them (DECISIONS P29), and the account's drafts.
    private fun forgetActive() {
        val account = session?.account
        val app = getApplication<Application>()
        closeActive()
        if (account != null) {
            previewProfiles.clear(previewProfileName(account.origin, account.id))
            viewModelScope.launch { val _ = runCatching { DraftStores.get(app).end(draftsKey(account)) } }
            viewModelScope.launch {
                withContext(Dispatchers.IO) { discardActiveDraftFiles(app) }
            }
        }
    }

    fun loadRecents() {
        viewModelScope.launch {
            val stored = withContext(Dispatchers.IO) { recentStore.all }
            val hidden = (deployments.accounts + removing).map { it.host }
            recents = stored.filter { (host) -> host !in hidden }
        }
    }

    fun removeRecent(host: String) {
        recentStore.remove(host)
        val origin = deploymentOrigin(host)
        if (origin != null && deployments.accounts.none { it.origin == origin }) {
            viewModelScope.launch {
                try {
                    withContext(Dispatchers.IO) { store.write(registrationKey(origin), null) }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // A later sign-in can register the deployment again.
                }
            }
        }
        loadRecents()
    }

    fun addDeployment(value: Boolean, initialHost: String? = null) {
        if (busy) return
        resetSignInRecovery()
        reconnectHost = initialHost
        adding = value
    }

    fun select(account: Account, onFailure: () -> Unit = {}) {
        when (selectionDecision(busy, session?.account, account, choices)) {
            SelectionDecision.NothingToDo -> return
            SelectionDecision.Refused -> return onFailure()
            SelectionDecision.Switch -> Unit
        }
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
        heldAccount = null
        startGuard.release()
        resetSignInRecovery()
        adding = false
        attach(account)
    }

    fun resetSignInRecovery() {
        reconnectHost = null
        endedHost = null
        signInError = null
    }

    /** Opens the address page with [host], or Welcome without one. */
    fun leaveEnded(host: String?) {
        reconnectHost = host
        endedHost = null
    }

    /** False when a sign-in cannot start now, or when [origin] is signed in already and opens instead. */
    private fun startsSignIn(origin: HttpUrl): Boolean {
        if (busy || session != null && !adding) return false
        if (session?.account?.origin == origin) {
            addDeployment(false)
            return false
        }
        choices.others.firstOrNull { it.origin == origin }?.let {
            select(it)
            return false
        }
        return true
    }

    /** Signs in with a pasted session token. [onFailure] gets the message for the token's field. */
    fun paste(origin: HttpUrl, text: String, onFailure: (Int) -> Unit) {
        val token = sessionToken(text) ?: return onFailure(R.string.token_invalid)
        if (!startsSignIn(origin)) return
        busy = true
        viewModelScope.launch {
            try {
                // Unlike a new OAuth grant, the token is not revoked on a failure: the user can try it again.
                activate(oauth.paste(origin, token), existing = false)
                getApplication<Application>().forgetCopied(token)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onFailure(when {
                    e is HttpFailure && e.status == 401 -> R.string.token_rejected
                    e.deploymentUnreachable -> R.string.token_unreachable
                    else -> R.string.sign_in_failed
                })
            } finally {
                busy = false
            }
        }
    }

    fun begin(endpoints: Endpoints) {
        if (!startsSignIn(endpoints.origin)) return
        busy = true
        resetSignInRecovery()
        viewModelScope.launch {
            try {
                val key = registrationKey(endpoints.origin)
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
            !endpoints.acceptsIssuer(data.data?.getQueryParameters("iss").orEmpty()) ||
            response?.state != original.state || code.isNullOrBlank() || verifier.isNullOrBlank()
        ) return fail(R.string.sign_in_cancelled)
        viewModelScope.launch {
            try {
                val account = oauth.exchange(endpoints, original.clientId, code, verifier)
                try {
                    activate(account, existing = false)
                } catch (e: Exception) {
                    val _ = runCatching { oauth.revoke(account.revokeUrl, account.clientId, account.tokens) }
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
                    ChatDraftStore({ null }, {}))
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
                val _ = runCatching { saved.remove(current.account) }
                error = R.string.revoke_failed
            } finally {
                signedIn = null
                busy = false
            }
        }
    }

    /** Signs out of a deployment that is not open. The open one has Sign out. */
    fun remove(account: Account) {
        if (busy || account !in choices.others) return
        removeAccount(account)
    }

    private fun removeAccount(account: Account) {
        removing += account
        viewModelScope.launch {
            try {
                // This also ends its background checks, and its preview data goes with the saved account.
                saved.session(account).signOut()
            } catch (e: CancellationException) {
                throw e
            } catch (_: SessionExpired) {
                // A background check ended it first.
            } catch (_: Exception) {
                val _ = runCatching { saved.remove(account) }
                error = R.string.revoke_failed
            } finally {
                removing -= account
            }
            removeRecent(account.host)
        }
    }

    private fun expired(current: Session) {
        if (current === session && !busy) {
            forgetActive()
            adding = false
            resetSignInRecovery()
            endedHost = current.account.host
        }
    }
}
