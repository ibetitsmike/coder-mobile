package com.coder.agents.ui

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.MutableContextWrapper
import android.net.Uri
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ViewGroup
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.ServiceWorkerClient
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import androidx.webkit.WebViewMediaIntegrityApiStatusConfig
import com.coder.agents.conversation.AppPreviewSignInResponse
import com.coder.agents.conversation.PreviewModel
import com.coder.agents.conversation.PreviewWebViewSlot
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

private const val bridge = "coderPreview"

// The web's message listener (PreviewFrame.tsx), in the wrapper page only.
private const val listenerScript = """
addEventListener("message", (event) => {
  if (event.data === "coder-preview-sign-in-needed" && event.source === frames[0]) $bridge.postMessage(event.origin);
});
"""

private val HttpUrl.origin get() = resolve("/")!!.toString().removeSuffix("/")
private fun forbidden() = WebResourceResponse("text/plain", "utf-8", 403, "Forbidden", emptyMap(), "".byteInputStream())
private fun Uri.isOn(origin: String) = toString().toHttpUrlOrNull()?.origin == origin

// wrapperHTML (PreviewFrame.tsx). The preview's own policy cannot stop it from
// navigating itself to another app, so frame-src keeps it on its origin.
internal fun previewWrapperHTML(address: AppPreviewSignInResponse, title: String): String {
    val policy = "default-src 'none'; style-src 'unsafe-inline'; frame-src ${address.origin}"
    return "<!doctype html><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
        "<meta http-equiv=\"Content-Security-Policy\" content=\"${escapeHTML(policy)}\">" +
        "<iframe src=\"${escapeHTML(address.url)}\" title=\"${escapeHTML(title)}\" sandbox=\"${escapeHTML(address.sandbox)}\"" +
        " referrerpolicy=\"no-referrer\" style=\"position:fixed;inset:0;width:100%;height:100%;border:0;background:#fff\"></iframe>"
}

private fun escapeHTML(text: String) = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    .replace("\"", "&quot;").replace("'", "&#39;")

// Without its own profile a preview would share cookies with every other web
// view of the app.
internal fun previewsSupported() = listOf(WebViewFeature.MULTI_PROFILE, WebViewFeature.WEB_MESSAGE_LISTENER,
    WebViewFeature.DOCUMENT_START_SCRIPT).all(WebViewFeature::isFeatureSupported)

// The profile keeps this after the view is released, so it must not hold the view.
private class DeploymentGuard(private val origin: String) : ServiceWorkerClient() {
    override fun shouldInterceptRequest(request: WebResourceRequest) = if (request.url.isOn(origin)) forbidden() else null
}

// Shows a page an agent wrote, so treat it as hostile. The view outlives its
// screen, which keeps the page across a tab switch and a rotation. Its context
// points at the activity only while it is attached. previewsSupported covers
// the required features.
@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility", "RequiresFeature")
internal class PreviewWebView(context: Context, private val model: PreviewModel) : PreviewWebViewSlot {
    private val app = context.applicationContext
    private val current = MutableContextWrapper(app)
    private val web = object : WebView(current) {
        // A drag in the page scrolls it. The panel's sheet would close instead.
        override fun onTouchEvent(event: MotionEvent): Boolean {
            if (event.actionMasked == MotionEvent.ACTION_DOWN) parent?.requestDisallowInterceptTouchEvent(true)
            return super.onTouchEvent(event)
        }
    }
    private val origin = model.deployment.origin
    private var owner: Any? = null
    private var loaded: AppPreviewSignInResponse? = null
    private var mount = -1
    val files = PreviewFiles()

    init {
        check(previewsSupported())
        // First, or the view starts with the shared default profile.
        WebViewCompat.setProfile(web, model.profile)
        PreviewProfiles(app).used(model.profile)
        // The preview is a frame in the deployment's page, so its session cookie
        // is a third-party one.
        WebViewCompat.getProfile(web).cookieManager.setAcceptThirdPartyCookies(web, true)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setGeolocationEnabled(false)
            // onCreateWindow stays unhandled, so a new window opens nowhere.
            setSupportMultipleWindows(true)
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.SAFE_BROWSING_ENABLE)) {
            WebSettingsCompat.setSafeBrowsingEnabled(web.settings, true)
        }
        // It would tell a page which app shows it.
        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEBVIEW_MEDIA_INTEGRITY_API_STATUS)) {
            WebSettingsCompat.setWebViewMediaIntegrityApiStatus(web.settings, WebViewMediaIntegrityApiStatusConfig.Builder(
                WebViewMediaIntegrityApiStatusConfig.WEBVIEW_MEDIA_INTEGRITY_API_DISABLED).build())
        }
        // A page's service worker sends its requests past the view's client. A
        // WebSocket cannot be stopped here, but the profile has no session for it.
        WebViewCompat.getProfile(web).serviceWorkerController.apply {
            serviceWorkerWebSettings.allowFileAccess = false
            serviceWorkerWebSettings.allowContentAccess = false
            setServiceWorkerClient(DeploymentGuard(origin))
        }
        web.webViewClient = object : WebViewClient() {
            // The wrapper is loaded as data, so every navigation of the top frame
            // comes from the preview.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = request.isForMainFrame

            // The wrapper itself arrives here as data. Nothing else may load in
            // the top frame, and nothing at all from the deployment.
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val allowed = if (request.isForMainFrame) request.url.scheme == "data" else !request.url.isOn(origin)
                return if (allowed) null else forbidden()
            }

            // The page has the focus, so the window never sees an Escape the page did not use.
            override fun onUnhandledKeyEvent(view: WebView, event: KeyEvent) {
                val window = current.baseContext as? Activity
                val used = event.keyCode == KeyEvent.KEYCODE_ESCAPE && event.action == KeyEvent.ACTION_DOWN &&
                    window?.onKeyDown(event.keyCode, event) == true
                if (!used) super.onUnhandledKeyEvent(view, event)
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                model.crashed()
                return true
            }
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()

            override fun onShowFileChooser(view: WebView, answer: ValueCallback<Array<Uri>>, params: FileChooserParams) =
                files.ask(params, answer)
        }
        WebViewCompat.addWebMessageListener(web, bridge, setOf(origin)) { _, message, source, isMainFrame, _ ->
            if (isMainFrame && source.isOn(origin)) message.data?.let { model.signInNeeded(it, mount) }
        }
        WebViewCompat.addDocumentStartJavaScript(web, listenerScript, setOf(origin))
    }

    fun attach(context: Context, owner: Any, pickers: PreviewFiles.Pickers): WebView {
        this.owner = owner
        files.pickers = pickers
        current.baseContext = context
        (web.parent as? ViewGroup)?.removeView(web)
        web.onResume()
        return web
    }

    // A new screen can attach before the old one lets go.
    fun detach(owner: Any) {
        if (this.owner !== owner) return
        this.owner = null
        files.pickers = null
        (web.parent as? ViewGroup)?.removeView(web)
        web.onPause()
        current.baseContext = app
    }

    fun show(address: AppPreviewSignInResponse, mount: Int, title: String) {
        if (loaded === address && this.mount == mount) return
        loaded = address
        this.mount = mount
        web.loadDataWithBaseURL("$origin/", previewWrapperHTML(address, title), "text/html", "utf-8", null)
    }

    override fun release() {
        owner = null
        files.picked(emptyList())
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
    }
}
