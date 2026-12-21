package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import com.coder.agents.ui.theme.CoderPalette
import org.json.JSONException
import org.json.JSONObject

private const val maxTokens = 2048

// Style the original source rather than rebuilding it. Shiki omits both LF and CRLF from its tokens.
internal fun shikiTokens(source: String, json: String, palette: CoderPalette): AnnotatedString? {
    val lines = try {
        JSONObject(json).optJSONArray("lines") ?: return null
    } catch (_: JSONException) {
        return null
    }
    val result = AnnotatedString.Builder().apply { append(source) }
    val colors = mutableMapOf<String, Color>()
    var count = 0
    var offset = 0
    for (i in 0 until lines.length()) {
        if (i > 0) {
            if (source.startsWith("\r\n", offset)) offset++
            if (source.getOrNull(offset) != '\n') return null
            offset++
        }
        val row = lines.optJSONArray(i) ?: return null
        if (row.length() > maxTokens - count) return null
        count += row.length()
        for (j in 0 until row.length()) {
            val token = row.optJSONArray(j) ?: return null
            val text = token.opt(0) as? String ?: return null
            if ('\n' in text || !source.startsWith(text, offset)) return null
            val color = when (val raw = token.opt(1)) {
                null, JSONObject.NULL -> null
                is String -> colors.getOrPut(raw) { hexColor(raw)?.readableOn(palette) ?: return null }
                else -> return null
            }
            val bits = when (val raw = token.opt(2)) {
                null, JSONObject.NULL -> 0
                is Int -> raw
                else -> return null
            }
            if (text.isNotEmpty() && (color != null || bits != 0)) {
                result.addStyle(spanStyle(color, bits), offset, offset + text.length)
            }
            offset += text.length
        }
    }
    return if (offset == source.length) result.toAnnotatedString() else null
}

// GitHub Light's orange parameter names have only 3.49:1 contrast on white.
private fun Color.readableOn(palette: CoderPalette): Color {
    val surface = palette.surfacePrimary
    val fg = compositeOver(surface).luminance() + 0.05f
    val bg = surface.luminance() + 0.05f
    return if (maxOf(fg, bg) >= 4.5f * minOf(fg, bg)) this else palette.contentWarning
}

private fun hexColor(value: String): Color? {
    if (!value.startsWith("#") || value.length != 4 && value.length != 7 && value.length != 9) return null
    val digits = value.substring(1)
    val expanded = if (digits.length == 3) digits.flatMap { listOf(it, it) }.joinToString("") else digits
    if (expanded.any { it.lowercaseChar() !in "0123456789abcdef" }) return null
    val parsed = expanded.toLongOrNull(16) ?: return null
    val rgba = if (expanded.length == 6) (parsed shl 8) or 0xFF else parsed
    return Color((rgba shr 24).toInt() and 0xFF, (rgba shr 16).toInt() and 0xFF,
        (rgba shr 8).toInt() and 0xFF, rgba.toInt() and 0xFF)
}

private fun spanStyle(color: Color?, bits: Int): SpanStyle {
    return SpanStyle(
        color = color ?: Color.Unspecified,
        fontWeight = if (bits and 2 != 0) FontWeight.Bold else null,
        fontStyle = if (bits and 1 != 0) FontStyle.Italic else null,
        textDecoration = when (bits and 12) {
            4 -> TextDecoration.Underline
            8 -> TextDecoration.LineThrough
            12 -> TextDecoration.Underline + TextDecoration.LineThrough
            else -> null
        },
    )
}
