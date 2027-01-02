package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.WindowHolder
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.wire.jsonBody
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.security.MessageDigest
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONException
import org.json.JSONObject

// A preview an open_preview call published.
internal data class AppPreviewTarget(
    val title: String,
    val workspaceId: String,
    val agentName: String,
    val slug: String,
    val urlPath: String? = null,
) {
    // AppPreviewSignInRequest (codersdk/apppreviews.go). Without a region coderd
    // picks the primary one.
    fun request(): JSONObject = JSONObject().put("agent_name", agentName).put("preview_slug", slug)
        .putOpt("url_path", urlPath)
}

// How to frame a preview. The web view trusts these fields, so decode checks
// them. The url can carry a sign-in token: never log it.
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
    class Failed(val message: String?) : PreviewPhase
    class Frame(val address: AppPreviewSignInResponse) : PreviewPhase
}

internal interface PreviewWebViewSlot {
    fun release()
}

// parseOpenPreviewResult (OpenPreviewTool.tsx). coderd checks the slug and the
// path in full on every request.
internal fun parseOpenPreviewResult(result: JSONObject?, failed: Boolean = false): AppPreviewTarget? {
    if (failed) return null
    fun text(key: String) = result?.opt(key) as? String
    val path = text("url_path")
    if (result?.has("url_path") == true && path?.startsWith("/") != true) return null
    return AppPreviewTarget(
        title = text("title")?.takeIf(::isPreviewTitle) ?: return null,
        workspaceId = text("workspace_id") ?: return null,
        agentName = text("agent_name") ?: return null,
        slug = text("preview_slug")?.takeIf { it.startsWith("preview--") } ?: return null,
        urlPath = path,
    )
}

internal data class PreviewPublication(
    val target: AppPreviewTarget,
    val mcpServerConfigId: String?,
)

// A durable tool message can contain only its result, without its call block.
internal fun ChatMessage.previewPublications(): List<PreviewPublication> {
    if (role != "tool") return emptyList()
    val calls = content.blocks.filterIsInstance<MessageBlock.Tool>().associateBy { it.id }
    return content.results.mapNotNull { (id, result) ->
        val name = result.name ?: calls[id]?.name
        if (name != "open_preview") return@mapNotNull null
        val output = result.value.fields() ?: return@mapNotNull null
        val target = parseOpenPreviewResult(output, result.failed) ?: return@mapNotNull null
        PreviewPublication(target, result.mcpServerConfigId ?: calls[id]?.mcpServerConfigId)
    }
}

// Control, format (including bidirectional overrides) and separator characters
// could disguise the title the user decides to open.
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

// Each account has its own web view storage (DECISIONS P29).
internal fun previewProfileName(origin: HttpUrl, userId: String): String {
    val digest = MessageDigest.getInstance("SHA-256")
        .digest("coder-preview\n$origin\n$userId".toByteArray(Charsets.UTF_8))
    return "preview-" + digest.joinToString("") { "%02x".format(it) }
}

// PreviewFrame.tsx: asks where the preview loads, frames it with the session
// the web view already has, and signs in only when the preview host asks.
internal class PreviewModel(
    val target: AppPreviewTarget,
    val deployment: HttpUrl,
    val profile: String,
    private val scope: CoroutineScope,
    private val request: suspend (path: String, body: JSONObject) -> JSONObject,
) {
    private var address by mutableStateOf<AppPreviewSignInResponse?>(null)
    private var signedIn by mutableStateOf<AppPreviewSignInResponse?>(null)
    private var signingIn by mutableStateOf(false)
    private var failure by mutableStateOf<PreviewPhase.Failed?>(null)
    private var loading: Job? = null
    private var signIn: Job? = null
    var slot: PreviewWebViewSlot? = null

    /** Runs before a sign-in starts. */
    var onSignIn: (() -> Unit)? = null

    /** Runs for an Escape the page did not use. */
    var onEscape: (() -> Unit)? = null
    val holder = WindowHolder()

    // Counts the loads. Each may sign in once.
    var mount by mutableIntStateOf(0)
        private set

    val phase: PreviewPhase
        get() {
            val current = signedIn ?: address
            return failure ?: if (current == null || signingIn) PreviewPhase.Loading else PreviewPhase.Frame(current)
        }

    val host get() = address?.origin?.removePrefix("https://")

    fun load() {
        if (address != null || failure != null || loading?.isActive == true) return
        loading = scope.launch { address = ask("address") }
    }

    fun reload() {
        mount++
        signIn?.cancel()
        signIn = null
        signingIn = false
        signedIn = null
        failure = null
        load()
    }

    // Script in the preview can send the same message, so a load signs in at
    // most once.
    fun signInNeeded(origin: String, mount: Int) {
        if (mount != this.mount || signIn != null || origin != address?.origin) return
        onSignIn?.invoke()
        signingIn = true
        signIn = scope.launch {
            signedIn = ask("sign-in")
            signingIn = false
        }
    }

    fun crashed() {
        release()
        failure = PreviewPhase.Failed(null)
    }

    fun release() {
        slot?.release()
        slot = null
    }

    fun close() {
        loading?.cancel()
        signIn?.cancel()
        release()
    }

    private suspend fun ask(path: String): AppPreviewSignInResponse? = try {
        AppPreviewSignInResponse.decode(request(path, target.request()), deployment)
            .also { if (it == null) failure = PreviewPhase.Failed(null) }
    } catch (e: IOException) {
        failure = PreviewPhase.Failed((e as? HttpFailure)?.apiMessage)
        null
    } catch (_: JSONException) {
        failure = PreviewPhase.Failed(null)
        null
    }
}

internal fun previewModel(session: Session, scope: CoroutineScope, target: AppPreviewTarget): PreviewModel {
    val origin = session.account.origin
    return PreviewModel(target, origin, previewProfileName(origin, session.account.id), scope) { path, body ->
        val url = origin.newBuilder().encodedPath("/api/experimental/workspaces").addPathSegment(target.workspaceId)
            .addPathSegment("app-previews").addPathSegment(path).build()
        JSONObject(session.request(Request.Builder().url(url).post(body.jsonBody()).build()))
    }
}
