package com.coder.agents.auth

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.Launcher
import com.coder.agents.alerts.AlertReceiver
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject

// The activity and WorkManager must share each Session's token rotation lock.
// The file lock is separate: all accounts share one encrypted document.
internal class SavedSessions(
    private val oauth: OAuth,
    private val read: suspend () -> JSONObject?,
    private val write: suspend (JSONObject?) -> Unit,
    private val removed: suspend (Account) -> Unit,
    private val ended: suspend () -> Unit = {},
) {
    private val file = Mutex()
    private val sessions = mutableMapOf<Account, Session>()
    private var loaded = false
    var deployments by mutableStateOf(Deployments())
        private set

    suspend fun load(): Deployments = file.withLock {
        if (!loaded) {
            deployments = Deployments.decode(read())
            loaded = true
        }
        deployments
    }

    suspend fun session(account: Account): Session = file.withLock {
        if (account !in deployments.accounts) throw SessionExpired()
        sessions.getOrPut(account) {
            Session(account, oauth) { updated ->
                if (updated == null) remove(account)
                else file.withLock {
                    if (account in deployments.accounts) write(deployments.encode())
                }
            }
        }
    }

    suspend fun select(account: Account, existing: Boolean) = file.withLock {
        check(!existing || account in deployments.accounts)
        val next = deployments.select(account)
        write(next.encode())
        loaded = true
        deployments = next
    }

    suspend fun detach(session: Session) {
        session.deactivate()
        file.withLock { sessions.remove(session.account, session) }
    }

    suspend fun remove(account: Account) {
        var present = false
        try {
            file.withLock {
                if (account !in deployments.accounts) {
                    write(deployments.encode())
                    return@withLock
                }
                present = true
                val next = Deployments(deployments.active?.takeUnless { it === account }, deployments.others - account)
                sessions.remove(account)
                deployments = next
                try {
                    removed(account)
                } finally {
                    write(next.encode())
                }
            }
        } finally {
            if (present) ended()
        }
    }

    companion object {
        private var instance: SavedSessions? = null

        @Synchronized
        fun get(context: Context): SavedSessions {
            instance?.let { return it }
            val app = context.applicationContext
            val store = CredentialStore(app)
            return SavedSessions(
                OAuth(),
                { store.read(sessionKey) },
                { store.write(sessionKey, it) },
                { forgetAccount(app, store, it) },
                { if (AlertReceiver.active == null) Launcher.accountEnded(app) },
            ).also { instance = it }
        }
    }
}
