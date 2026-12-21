package com.coder.agents.ui

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.ConsoleMessage
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebMessage
import android.webkit.WebMessagePort
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.net.toUri
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private const val origin = "https://appassets.androidplatform.net"
private const val page = "$origin/render.html"

internal enum class OfflinePage(val folder: String) {
    Diagram("diagram"), Icon("icon");

    suspend fun render(context: Context, data: String) = withContext(Dispatchers.Main) { open(context, data) }
}

// The page never joins the view tree. Only that page's bundled assets are reachable. No JS bridge,
// navigation, file or network access; the one-use port carries the source as data, not script.
@SuppressLint("SetJavaScriptEnabled")
private suspend fun OfflinePage.open(context: Context, data: String): String? {
    val response = CompletableDeferred<String?>()
    val web = WebView(context)
    var port: WebMessagePort? = null
    return try {
        web.settings.apply {
            blockNetworkLoads = true
            allowFileAccess = false
            allowContentAccess = false
            cacheMode = WebSettings.LOAD_NO_CACHE
            javaScriptEnabled = true
        }
        web.webChromeClient = object : WebChromeClient() {
            override fun onConsoleMessage(consoleMessage: ConsoleMessage) = true
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                val asset = when (request.url.toString()) {
                    page -> "$folder/render.html"
                    "$origin/preview.js" -> "$folder/preview.js"
                    "$origin/mermaid.js" if this@open == OfflinePage.Diagram -> "mermaid/mermaid.js"
                    else -> return WebResourceResponse("text/plain", "UTF-8", null)
                }
                val type = if (asset.endsWith(".js")) "application/javascript" else "text/html"
                return WebResourceResponse(type, "UTF-8", context.assets.open(asset))
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                response.complete(null)
                return true
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (url != page || port != null || !response.isActive) return
                try {
                    val (local, remote) = view.createWebMessageChannel()
                    port = local
                    local.setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
                        override fun onMessage(port: WebMessagePort, message: WebMessage) {
                            response.complete(message.data)
                        }
                    })
                    view.postWebMessage(WebMessage(data, arrayOf(remote)), origin.toUri())
                } catch (_: IllegalStateException) {
                    response.complete(null)
                }
            }
        }
        web.loadUrl(page)
        response.await()
    } finally {
        response.cancel()
        try {
            port?.close()
        } finally {
            web.destroy()
        }
    }
}
