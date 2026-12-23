package com.coder.agents.ui

import android.os.SystemClock
import android.util.LruCache
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalContext
import com.coder.agents.conversation.thumbnailSource
import com.coder.agents.ui.theme.CoderDarkPalette
import com.coder.agents.ui.theme.CoderTheme
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl

internal class DeploymentIcons(private val origin: HttpUrl?) {
    private data class Key(val url: HttpUrl, val filter: String?)

    private class Entry {
        val lock = Mutex()
        var image by mutableStateOf<ImageBitmap?>(null)
        var retryAt = 0L
    }

    private val entries = object : LruCache<Key, Entry>(64) {
        override fun create(key: Key) = Entry()
    }

    @Composable
    fun image(value: String?, load: Boolean = true): ImageBitmap? {
        if (origin == null || value == null) return null
        // Administrators and sign-in providers choose these images, not messages, so as on the web
        // another host needs no consent (DECISIONS P44).
        val request = remember(this, value) { thumbnailSource(value, origin)?.request(consented = true) } ?: return null
        val context = LocalContext.current.applicationContext
        val dark = CoderTheme.colors == CoderDarkPalette
        val filter = remember(request.url, dark) { deploymentIconFilter(request.url, dark, origin) }
        val entry = remember(this, request.url, filter) { entries.get(Key(request.url, filter)) }
        if (load) LaunchedEffect(entry) {
            // The sheet and many visible rows can all reference the same icon.
            entry.lock.withLock {
                if (entry.image != null || SystemClock.elapsedRealtime() < entry.retryAt) return@withLock
                entry.image = loadDeploymentIcon(context, request, filter)
                if (entry.image == null) entry.retryAt = SystemClock.elapsedRealtime() + 60_000
            }
        }
        return entry.image
    }
}
