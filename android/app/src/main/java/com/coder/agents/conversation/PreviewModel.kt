package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.chats.optional
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.security.MessageDigest
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

// A preview an open_preview call published: the web's NewPreviewTab
// (utils/rightPanelTabs.ts), parsed by parseOpenPreviewResult.
internal data class AppPreviewTarget(
    val id: String,
    val title: String,
    val workspaceId: String,
    val agentName: String,
    val slug: String,
    val urlPath: String? = null,
) {
    // The address and sign-in body. The app has no proxy selection, so the
    // region is left out, which picks the primary.
    fun request() = AppPreviewSignInRequest(agentName, slug, urlPath)
}

// AppPreviewSignInRequest (codersdk/apppreviews.go).
internal class AppPreviewSignInRequest(
    val agentName: String,
    val previewSlug: String,
    val urlPath: String? = null,
) {
    fun encode(): JSONObject = JSONObject()
        .put("agent_name", agentName)
        .put("preview_slug", previewSlug)
        .also { urlPath?.let { path -> it.put("url_path", path) } }
}

// AppPreviewSignInResponse: how a client frames a preview. The decode checks
// what framing requires, because the web view trusts these fields.
internal class AppPreviewSignInResponse(val url: String, val origin: String, val sandbox: String) {
    companion object {
        private val sandboxTokens = setOf("allow-scripts", "allow-same-origin", "allow-forms")

        fun decode(data: JSONObject, deploymentOrigin: HttpUrl): AppPreviewSignInResponse? {
            val origin = data.string("origin")
            val url = data.string("url")
            val sandbox = data.string("sandbox")
            val parsedOrigin = originOf(origin) ?: return null
            // The wrapper page's origin is the deployment origin; a preview on
            // it could script the wrapper itself.
            if (parsedOrigin.sameOrigin(deploymentOrigin)) return null
            val parsedUrl = try {
                URI(url)
            } catch (_: URISyntaxException) {
                return null
            }
            if (!parsedUrl.sameOrigin(parsedOrigin)) return null
            if (sandbox.split(' ').any { it.isNotEmpty() && it !in sandboxTokens }) return null
            return AppPreviewSignInResponse(url, origin, sandbox)
        }

        // Only an origin: https, a host, no user info, path, query or
        // fragment.
        private fun originOf(value: String): URI? = try {
            val parsed = URI(value)
            if (parsed.scheme == "https" && !parsed.host.isNullOrEmpty() && parsed.rawUserInfo == null &&
                parsed.rawPath.isNullOrEmpty() && parsed.rawQuery == null && parsed.rawFragment == null
            ) parsed else null
        } catch (_: URISyntaxException) {
            null
        }

        private fun URI.sameOrigin(other: URI) = scheme == other.scheme &&
            host.equals(other.host, ignoreCase = true) && effectivePort() == other.effectivePort()

        private fun URI.sameOrigin(other: HttpUrl) = scheme == other.scheme &&
            host.equals(other.host, ignoreCase = true) && effectivePort() == other.port

        private fun URI.effectivePort() = if (port == -1) 443 else port
    }
}

internal sealed interface PreviewPhase {
    data object Loading : PreviewPhase

    data class Failed(val message: String?) : PreviewPhase

    // The address to frame, from the address or the sign-in request.
    data class Frame(val address: AppPreviewSignInResponse) : PreviewPhase
}

// A panel tab's kept web view (iOS AppPreviewWebViewSlot): the ui layer sets
// it when it builds one, and release destroys it.
internal interface PreviewWebViewSlot {
    fun release()
}

// parseOpenPreviewResult (OpenPreviewTool.tsx:20-50). coderd checks the slug
// and path in full on every request, so only their shape is checked here.
internal fun parseOpenPreviewResult(result: JSONObject?, toolId: String): AppPreviewTarget? {
    if (result == null) return null
    val title = result.optional("title") ?: return null
    if (!isPreviewTitle(title)) return null
    val workspaceId = result.optional("workspace_id") ?: return null
    val agentName = result.optional("agent_name") ?: return null
    val slug = result.optional("preview_slug")?.takeIf { it.startsWith("preview--") } ?: return null
    val urlPath = if (result.has("url_path")) {
        // The web rejects a null url_path like a non string one.
        result.optional("url_path")?.takeIf { it.startsWith("/") } ?: return null
    } else null
    return AppPreviewTarget(toolId, title, workspaceId, agentName, slug, urlPath)
}

// 1 to 80 code points, none a control, format (bidirectional overrides among
// them), line or paragraph separator, which could disguise the title the
// user decides to open.
internal fun isPreviewTitle(title: String): Boolean {
    if (title.codePointCount(0, title.length) !in 1..80) return false
    var index = 0
    while (index < title.length) {
        val codePoint = title.codePointAt(index)
        when (Character.getType(codePoint)) {
            Character.CONTROL.toInt(), Character.FORMAT.toInt(), Character.LINE_SEPARATOR.toInt(),
            Character.PARAGRAPH_SEPARATOR.toInt() -> return false
        }
        index += Character.charCount(codePoint)
    }
    return true
}

// The web view storage previews load with, one per account, so a preview
// host's session cookie outlives the sheet but never passes to another
// account on the device (iOS AppPreviewDataStore.identifier).
internal fun previewProfileName(origin: HttpUrl, userId: String): String {
    val digest = MessageDigest.getInstance("SHA-256")
        .digest("coder-preview\n$origin\n$userId".toByteArray(Charsets.UTF_8))
    // RFC 9562 version 8 (custom), variant 10.
    digest[6] = ((digest[6].toInt() and 0x0F) or 0x80).toByte()
    digest[8] = ((digest[8].toInt() and 0x3F) or 0x80).toByte()
    val hex = digest.copyOf(16).joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    return "${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}"
}

// PreviewFrame (RightPanel/PreviewFrame.tsx): fetches where the preview loads
// on every open, frames it with the preview session it already has, and signs
// in only when the preview host says that session is missing.
internal class PreviewModel(
    val target: AppPreviewTarget,
    internal val deploymentOrigin: HttpUrl,
    internal val userId: String,
    private val requestAddress: suspend (AppPreviewSignInRequest) -> AppPreviewSignInResponse,
    private val requestSignIn: suspend (AppPreviewSignInRequest) -> AppPreviewSignInResponse,
    private val scope: CoroutineScope,
) {
    private var address by mutableStateOf<AppPreviewSignInResponse?>(null)
    private var addressError by mutableStateOf<String?>(null)
    private var addressFailed = false
    private var fetchingAddress = false

    // One mount of the web's SignInOnRequestFrame: a reload starts a new one,
    // which loads the frame again and may sign in again.
    var mount by mutableStateOf(0)
        private set
    private var signInRequested = false
    private var signingIn by mutableStateOf(false)
    private var signedIn by mutableStateOf<AppPreviewSignInResponse?>(null)
    private var signInError by mutableStateOf<String?>(null)
    internal var slot: PreviewWebViewSlot? = null

    val phase: PreviewPhase
        get() {
            val current = address ?: return addressError?.let(PreviewPhase::Failed) ?: PreviewPhase.Loading
            signInError?.let { return PreviewPhase.Failed(it) }
            if (signingIn) return PreviewPhase.Loading
            return PreviewPhase.Frame(signedIn ?: current)
        }

    // new URL(address.origin).host: the host and any port.
    val host: String?
        get() {
            val url = address?.origin?.toHttpUrlOrNull() ?: return null
            return if (url.port == 443) url.host else "${url.host}:${url.port}"
        }

    suspend fun load() {
        if (address != null || fetchingAddress) return
        fetchingAddress = true
        try {
            address = requestAddress(target.request())
            addressError = null
            addressFailed = false
        } catch (e: CancellationException) {
            throw e
        } catch (e: IOException) {
            addressError = (e as? HttpFailure)?.apiMessage
            addressFailed = true
        } finally {
            fetchingAddress = false
        }
    }

    // The header's Reload: frames the preview again and, after an address
    // error, fetches the address again.
    fun reload() {
        mount += 1
        signInRequested = false
        signingIn = false
        signedIn = null
        signInError = null
        if (addressFailed) {
            addressError = null
            addressFailed = false
            scope.launch { load() }
        }
    }

    // The preview host's coder-preview-sign-in-needed message from the framed
    // preview. Script in the preview can post it too, so a mount signs in at
    // most once, and only for the address's own origin.
    fun signInNeeded(origin: String, mount: Int) {
        if (mount != this.mount || signInRequested) return
        val current = address ?: return
        if (origin != current.origin) return
        signInRequested = true
        signingIn = true
        scope.launch {
            try {
                val response = requestSignIn(target.request())
                if (mount != this@PreviewModel.mount) return@launch
                signedIn = response
            } catch (e: CancellationException) {
                throw e
            } catch (e: IOException) {
                if (mount != this@PreviewModel.mount) return@launch
                signInError = (e as? HttpFailure)?.apiMessage
            }
            signingIn = false
        }
    }

    // Drops the tab's web view, when the model leaves the live limit, the tab
    // closes or the preview loads again.
    internal fun release() {
        slot?.release()
        slot = null
    }
}

// The preview endpoints (api/queries/previews.ts). Fetching the address mints
// no key; signing in to the preview host does.
internal fun PreviewModel(
    session: Session,
    scope: CoroutineScope,
    target: AppPreviewTarget,
): PreviewModel {
    val origin = session.account.origin
    fun url(path: String): HttpUrl {
        require(validResourceId(target.workspaceId))
        return origin.resolve("/api/experimental/workspaces")!!.newBuilder()
            .addPathSegment(target.workspaceId).addPathSegment("app-previews").addPathSegment(path).build()
    }
    suspend fun send(path: String, request: AppPreviewSignInRequest): AppPreviewSignInResponse {
        val body = request.encode().toString().toRequestBody("application/json".toMediaType())
        val data = JSONObject(session.request(Request.Builder().url(url(path)).post(body).build()))
        return AppPreviewSignInResponse.decode(data, origin) ?: throw IOException()
    }
    return PreviewModel(target, origin, session.account.id, { send("address", it) }, { send("sign-in", it) }, scope)
}
