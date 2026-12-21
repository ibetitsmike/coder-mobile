package com.coder.agents.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import com.coder.agents.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject

private val diagramSlot = Semaphore(1)

internal sealed interface DiagramResult {
    class Image(val bitmap: Bitmap, val description: String) : DiagramResult
    class Error(val message: String) : DiagramResult
}

internal suspend fun renderDiagram(context: Context, source: String, dark: Boolean): DiagramResult {
    val stopped = DiagramResult.Error(context.getString(R.string.diagram_stopped))
    if (source.length > 50_000) return stopped
    return diagramSlot.withPermit {
        try {
            withTimeoutOrNull(10_000) {
                val data = JSONObject().put("source", source).put("dark", dark)
                val response = OfflinePage.Diagram.render(context, data.toString()) ?: return@withTimeoutOrNull null
                withContext(Dispatchers.Default) { decodeDiagram(response) }
            } ?: stopped
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            stopped
        }
    }
}

private fun decodeDiagram(response: String): DiagramResult? {
    val json = JSONObject(response)
    if (json.has("error")) return DiagramResult.Error(json.getString("error"))
    val png = json.optString("png")
    if (png.isEmpty() || png.length > 9_000_000) return null
    val data = Base64.decode(png, Base64.DEFAULT)
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
    if (bounds.outWidth !in 1..2048 || bounds.outHeight !in 1..2048 || bounds.outWidth * bounds.outHeight > 1_510_000) return null
    val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size) ?: return null
    val label = listOf(json.optString("title"), json.optString("description")).filter { it.isNotBlank() }
    return DiagramResult.Image(bitmap, label.joinToString(". ").ifBlank { json.optString("type") })
}
