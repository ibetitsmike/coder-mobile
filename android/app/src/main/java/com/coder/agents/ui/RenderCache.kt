package com.coder.agents.ui

import android.util.LruCache
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.text.AnnotatedString

internal data class CodeKey(val source: String, val language: String?, val path: String?, val dark: Boolean)
internal data class DiagramKey(val source: String, val dark: Boolean)

// Held for one visit to a chat. A message that scrolls out of the list loses its composition,
// so without this it would download, draw and highlight everything again when it returns.
internal class RenderCache {
    // By address, or by the whole data URL of an inline image.
    val images = object : LruCache<String, ImageBitmap>(8 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ImageBitmap) = value.asAndroidBitmap().allocationByteCount
    }
    val code = object : LruCache<CodeKey, AnnotatedString>(128 * 1024) {
        override fun sizeOf(key: CodeKey, value: AnnotatedString) = value.length
    }
    // One diagram can take 6 MB.
    val diagrams = LruCache<DiagramKey, DiagramResult.Image>(2)
}

internal val LocalRenderCache = staticCompositionLocalOf<RenderCache?> { null }
