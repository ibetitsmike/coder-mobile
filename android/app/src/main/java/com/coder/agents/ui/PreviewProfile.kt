package com.coder.agents.ui

import android.os.Handler
import android.os.Looper
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewFeature
import com.coder.agents.conversation.previewProfileName
import okhttp3.HttpUrl

// Drops the account's preview web view storage (iOS AppPreviewDataStore
// teardown). The profile outlives the sheet so a preview host's session
// cookie survives a tab switch, but it never passes to another account on
// the device.
internal fun purgePreviewProfile(origin: HttpUrl, userId: String) {
    Handler(Looper.getMainLooper()).post {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) return@post
        runCatching { ProfileStore.getInstance().deleteProfile(previewProfileName(origin, userId)) }
    }
}
