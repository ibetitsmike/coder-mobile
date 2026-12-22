package com.coder.agents.ui

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.webkit.CookieManager
import android.webkit.GeolocationPermissions
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import com.coder.agents.conversation.AppPreviewSignInResponse
import com.coder.agents.conversation.PreviewModel
import com.coder.agents.conversation.PreviewWebViewSlot
import com.coder.agents.conversation.previewProfileName
import okhttp3.HttpUrl

private const val messageName = "coderPreview"

// The web's message listener, injected at document start so the wrapper's CSP
// needs no script-src. Swift checks the origin on receipt.
private const val listenerScript = """
    addEventListener("message", (event) => {
      if (event.data === "coder-preview-sign-in-needed" && event.source === frames[0]) {
        window.coderPreview.postMessage(event.origin);
      }
    });
"""

// An allowed origin rule (scheme://host:port) for the deployment origin. The
// default https port is implied by the rule format.
internal fun previewOriginRule(origin: HttpUrl): String =
    "${origin.scheme}://${origin.host}${if (origin.port == 443) "" else ":${origin.port}"}"

private fun sameOrigin(uri: Uri, origin: HttpUrl): Boolean = uri.scheme == origin.scheme &&
    uri.host.equals(origin.host, ignoreCase = true) && (if (uri.port == -1) 443 else uri.port) == origin.port

// wrapperHTML (PreviewFrame.tsx). The preview's own CSP cannot stop it
// navigating to another app, so frame-src keeps it on its origin; style-src
// allows only the inline style that sizes the frame. The wrapper page's
// origin is the deployment origin, so the preview host's sign-in message
// reaches the app through it.
internal fun previewWrapperHTML(address: AppPreviewSignInResponse, title: String): String {
    val policy = "default-src 'none'; style-src 'unsafe-inline'; frame-src ${address.origin}"
    return "<!doctype html>" +
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
        "<meta http-equiv=\"Content-Security-Policy\" content=\"${escapeHTML(policy)}\">" +
        "<iframe src=\"${escapeHTML(address.url)}\" title=\"${escapeHTML(title)}\"" +
        " sandbox=\"${escapeHTML(address.sandbox)}\"" +
        " referrerpolicy=\"no-referrer\"" +
        " style=\"position:fixed;inset:0;width:100%;height:100%;border:0;background:#fff\">" +
        "</iframe>"
}

// escapeHTML (lodash escape).
internal fun escapeHTML(text: String): String = buildString(text.length) {
    for (character in text) {
        when (character) {
            '&' -> append("&amp;")
            '<' -> append("&lt;")
            '>' -> append("&gt;")
            '"' -> append("&quot;")
            '\'' -> append("&#39;")
            else -> append(character)
        }
    }
}

// A panel tab's kept web view: it survives tab switches, rotations and
// leaving the chat, and its model's release destroys it.
internal class KeptPreviewWebView : PreviewWebViewSlot {
    var webView: WebView? = null
    private var loaded: Pair<AppPreviewSignInResponse, Int>? = null

    @SuppressLint("SetJavaScriptEnabled")
    fun create(context: Context, model: PreviewModel): WebView {
        val web = WebView(context)
        // Set the profile before anything else touches the web view, so no
        // request or storage escapes into the default profile.
        if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
            WebViewCompat.setProfile(web, previewProfileName(model.deploymentOrigin, model.userId))
        }
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = false
            mediaPlaybackRequiresUserGesture = true
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.SAFE_BROWSING_ENABLE)) {
            WebSettingsCompat.setSafeBrowsingEnabled(web.settings, true)
        }
        // The preview host may set its session cookie from a framed response,
        // which is a third-party cookie from the wrapper's origin.
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
        web.setDownloadListener { _, _, _, _, _ -> }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame) return false
                return !sameOrigin(request.url, model.deploymentOrigin)
            }

            // The renderer died; drop the dead view and load the preview
            // again, like the web's frame unload.
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                model.release()
                model.reload()
                return true
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) {
                callback.invoke(origin, false, false)
            }

            override fun onPermissionRequest(request: PermissionRequest) {
                request.deny()
            }

            override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean,
                resultMsg: Message?): Boolean = false
        }
        // Only the wrapper page may open a message port to the app; script in
        // the preview cannot reach it (WebViewCompat injects coderPreview into
        // the allowed origins only).
        val rule = previewOriginRule(model.deploymentOrigin)
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
            WebViewCompat.addWebMessageListener(web, messageName, setOf(rule),
                object : WebViewCompat.WebMessageListener {
                    override fun onPostMessage(view: WebView, message: WebMessageCompat, sourceOrigin: Uri,
                        isMainFrame: Boolean, replyProxy: androidx.webkit.JavaScriptReplyProxy) {
                        if (!isMainFrame || !sameOrigin(sourceOrigin, model.deploymentOrigin)) return
                        model.signInNeeded(message.data ?: return, model.mount)
                    }
                })
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(web, listenerScript, setOf(rule))
        }
        // Previews have no reason to debug their pages through adb.
        WebView.setWebContentsDebuggingEnabled(false)
        webView = web
        return web
    }

    // The wrapper page is the deployment origin itself, so the framed
    // preview's sign-in message reaches the app. A mount reloads the frame,
    // which may sign in again.
    fun load(web: WebView, model: PreviewModel, address: AppPreviewSignInResponse) {
        val load = address to model.mount
        if (loaded == load) return
        loaded = load
        web.loadDataWithBaseURL(model.deploymentOrigin.toString(), previewWrapperHTML(address, model.target.title),
            "text/html", "utf-8", null)
    }

    override fun release() {
        val web = webView ?: return
        webView = null
        loaded = null
        Handler(Looper.getMainLooper()).post { web.destroy() }
    }
}
