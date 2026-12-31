package com.coder.agents

import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import androidx.glance.appwidget.updateAll
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.OAuth
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.appLockKey
import com.coder.agents.auth.configuredKey
import com.coder.agents.auth.preferences
import com.coder.agents.chats.AttentionSnapshot
import com.coder.agents.chats.loadAttention
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.Request

// One turn sends several events in its first seconds.
private const val minAttentionRefreshMillis = 5_000L
internal const val needsYouId = "needs_you"
private const val routePrefix = "com.coder.agents.OPEN."

internal class ChatRoute(val key: String) : AppEntry {
    companion object {
        private val keyFormat = Regex("[0-9a-f]{64}")

        fun from(action: String?): ChatRoute? {
            if (action == null || !action.startsWith(routePrefix)) return null
            return action.removePrefix(routePrefix).takeIf(keyFormat::matches)?.let(::ChatRoute)
        }
    }
}

internal fun Context.chatIntent(key: String) = Intent(this, MainActivity::class.java).setAction(routePrefix + key)

internal object Launcher {
    private val refresh = Mutex()
    private val publication = Mutex()
    private val snapshot = MutableStateFlow<AttentionSnapshot?>(null)
    val updates = snapshot.asStateFlow()
    private var revision = 0L
    private var published: Pair<Int, String?>? = null

    suspend fun bind(context: Context) = refresh.withLock { bindIfNeeded(context) }

    private suspend fun bindIfNeeded(context: Context) {
        val initial = publication.withLock {
            val current = snapshot.value
            if (current == null && revision != 0L) return
            if (current != null && current.isFresh(System.currentTimeMillis())) return
            revision
        }
        val fresh = try {
            withContext(Dispatchers.IO) {
                val account = SavedSessions.get(context).load().active ?: return@withContext null
                val prefs = context.preferences(account)
                if (!prefs.getBoolean(configuredKey, false) || prefs.getBoolean(appLockKey, false)) return@withContext null
                val oauth = OAuth()
                val asked = System.currentTimeMillis()
                val rows = loadAttention(account.origin, account.id) { url ->
                    oauth.request(Request.Builder().url(url).build(), account.tokens.access)
                }
                AttentionSnapshot.create(account.preferenceKey, account.host, rows, asked)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: HttpFailure) {
            if (e.status != 401 && e.status != 403) return
            null
        } catch (_: Exception) {
            return
        }
        publication.withLock {
            if (revision == initial) apply(context, fresh)
        }
    }

    suspend fun resolve(signedIn: SignedIn, key: String): String? {
        if (signedIn.lockEnabled) return null
        val scope = signedIn.session.account.preferenceKey
        val current = snapshot.value?.takeIf { it.account == scope && it.isFresh(System.currentTimeMillis()) }
            ?: fetch(signedIn) ?: throw IOException()
        return current.resolve(scope, key)
    }

    private suspend fun fetch(signedIn: SignedIn): AttentionSnapshot? = try {
        withContext(Dispatchers.Default) {
            val account = signedIn.session.account
            val asked = System.currentTimeMillis()
            val rows = loadAttention(account.origin, account.id, signedIn.session::get)
            AttentionSnapshot.create(account.preferenceKey, account.host, rows, asked)
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    suspend fun sync(context: Context, signedIn: SignedIn?) {
        if (signedIn == null) return publish(context, null)
        val previous = snapshot.value
        if (previous != null && previous.account != signedIn.session.account.preferenceKey) publish(context, null)
        for (change in signedIn.chats.attentionChanges) {
            publish(context, signedIn)
            delay(minAttentionRefreshMillis)
        }
    }

    suspend fun accountEnded(context: Context) {
        // Account cleanup can cancel the worker that called this, so finish the UI cleanup regardless.
        withContext(NonCancellable) {
            runCatching {
                if (SavedSessions.get(context).load().active == null) {
                    publication.withLock {
                        apply(context, null)
                        // An empty snapshot with a nonzero revision would make the next bind skip loading.
                        revision = 0L
                    }
                }
            }
            runCatching { AgentWidget().updateAll(context) }
        }
    }

    private suspend fun publish(context: Context, signedIn: SignedIn?) {
        if (signedIn == null) publication.withLock { apply(context, null) }
        else refresh.withLock {
            val next = fetch(signedIn) ?: return
            publication.withLock { apply(context, next) }
        }
        withContext(NonCancellable) { runCatching { AgentWidget().updateAll(context) } }
    }

    private suspend fun apply(context: Context, next: AttentionSnapshot?) {
        revision++
        snapshot.value = next
        val shortcut = (next?.needsYou ?: 0) to next?.takeIf { it.needsYou > 0 }?.items?.first()?.route
        if (shortcut != published) withContext(NonCancellable + Dispatchers.IO) {
            runCatching { context.setShortcut(next) }.onSuccess { published = shortcut }
        }
    }
}

private fun Context.setShortcut(snapshot: AttentionSnapshot?) {
    val manager = getSystemService(ShortcutManager::class.java)
    if (snapshot == null || snapshot.needsYou == 0) {
        manager.disableShortcuts(listOf(needsYouId))
        return
    }
    val label = getString(R.string.shortcut_needs_you, snapshot.needsYou)
    manager.pushDynamicShortcut(ShortcutInfo.Builder(this, needsYouId)
        .setShortLabel(label)
        .setIcon(Icon.createWithResource(this, R.drawable.shortcut_needs_you))
        .setIntent(chatIntent(snapshot.items.first().route))
        .build())
}
