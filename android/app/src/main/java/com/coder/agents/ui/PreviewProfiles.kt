package com.coder.agents.ui

import android.annotation.SuppressLint
import android.content.Context
import androidx.core.content.edit
import androidx.webkit.ProfileStore
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewFeature

// The web view profiles previews used, one per account. Remembering them keeps
// a launch without previews from starting WebView. Only a supported WebView
// adds a name.
@SuppressLint("RequiresFeature")
internal class PreviewProfiles(context: Context) {
    private val prefs = context.getSharedPreferences("preview-profiles", Context.MODE_PRIVATE)
    private val names get() = prefs.getStringSet("names", null).orEmpty()

    fun used(name: String) {
        if (name !in names) prefs.edit { putStringSet("names", names + name) }
    }

    // WebView cannot delete a profile this process loaded, so clear it now.
    // The next launch deletes it.
    fun clear(name: String) {
        if (name !in names) return
        val profile = ProfileStore.getInstance().getProfile(name) ?: return
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
            WebStorageCompat.deleteBrowsingData(profile.webStorage) {}
        } else {
            profile.cookieManager.removeAllCookies(null)
            profile.cookieManager.flush()
            profile.webStorage.deleteAllData()
        }
    }

    // Before anything loads a profile.
    fun keepOnly(accounts: Set<String>) {
        val stale = names - accounts
        if (stale.isEmpty()) return
        val store = ProfileStore.getInstance()
        val deleted = stale.filter { it !in store.allProfileNames || runCatching { store.deleteProfile(it) }.isSuccess }
        prefs.edit { putStringSet("names", names - deleted.toSet()) }
    }
}
