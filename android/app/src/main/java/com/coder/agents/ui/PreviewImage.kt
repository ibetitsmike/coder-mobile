package com.coder.agents.ui

import android.content.Context
import android.graphics.Bitmap
import android.util.Base64
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.coder.agents.auth.coderHttp
import com.coder.agents.auth.download
import com.coder.agents.conversation.ChatAttachment
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.unknownMedia
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONObject

internal val LocalImageOrigin = staticCompositionLocalOf<HttpUrl?> { null }
private val imageSlots = Semaphore(2)

private const val thumbnailLimit = 512 * 1024
private val iconSlot = Semaphore(1)

internal suspend fun loadThumbnail(request: Request?) = loadPreview(request, maxBytes = thumbnailLimit, edge = 128)

// Even a deployment-relative URL is supplied content, not an authenticated attachment ID.
internal suspend fun loadPreview(request: Request?, maxBytes: Int, edge: Int, inline: ChatAttachment? = null): ImageBitmap? {
    if (request == null && inline == null) return null
    return readImage {
        val bytes = inline?.bytes { throw IOException() } ?: coderHttp.download(requireNotNull(request), maxBytes)
        MemoryAttachment(FileInfo("", inline?.media ?: unknownMedia), bytes).bitmap(edge, inline?.media).asImageBitmap()
    }
}

internal suspend fun loadDeploymentIcon(context: Context, request: Request, filter: String?): ImageBitmap? = readImage {
    val bytes = coderHttp.download(request, thumbnailLimit)
    val head = bytes.decodeToString(endIndex = minOf(bytes.size, 256)).removePrefix("\uFEFF").trimStart()
    val svg = request.url.encodedPath.endsWith(".svg", true) || head.startsWith("<svg") || head.startsWith("<?xml")
    if (svg) return@readImage renderIcon(context, bytes, "image/svg+xml", filter)

    val image = MemoryAttachment(FileInfo("", unknownMedia), bytes).bitmap(128)
    if (filter == null) return@readImage image.asImageBitmap()
    val png = ByteArrayOutputStream()
    if (!image.compress(Bitmap.CompressFormat.PNG, 100, png)) return@readImage null
    renderIcon(context, png.toByteArray(), "image/png", filter)
}

private suspend fun renderIcon(context: Context, bytes: ByteArray, mime: String, filter: String?): ImageBitmap? {
    val source = "data:$mime;base64," + Base64.encodeToString(bytes, Base64.NO_WRAP)
    val payload = JSONObject().put("source", source).put("filter", filter).toString()
    val png = iconSlot.withPermit {
        try {
            withTimeoutOrNull(5_000) { OfflinePage.Icon.render(context, payload) }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            null
        }
    }
    if (png.isNullOrEmpty() || png.length > 128 * 1024) return null
    val raster = Base64.decode(png, Base64.DEFAULT)
    return MemoryAttachment(FileInfo("", "image/png"), raster).bitmap(128, "image/png").asImageBitmap()
}

private suspend fun readImage(read: suspend () -> ImageBitmap?): ImageBitmap? = try {
    imageSlots.withPermit { withContext(Dispatchers.IO) { read() } }
} catch (_: IOException) {
    null
} catch (_: IllegalArgumentException) {
    null
}
