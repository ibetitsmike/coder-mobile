package com.coder.agents.conversation

import org.json.JSONArray
import org.json.JSONObject

/** An image or other media that a tool returned as base64. [file] is null when the app cannot show its [type]. */
internal data class ToolMedia(val type: String, val file: ChatAttachment?, val text: String = "")

// parseMediaToolResult (tools/utils.ts:262-276), and ComputerRenderer (Tool.tsx:806-874) for the computer tool.
internal fun JSONObject.toolMedia(tool: String?, call: String): ToolMedia? {
    val result = opt("result")
    if (tool == "computer") {
        val blocks = when (result) {
            is JSONArray -> (0 until result.length()).mapNotNull(result::optJSONObject)
            is JSONObject -> listOf(result)
            else -> return null
        }
        // The chat already shows an attached screenshot as a file.
        if (blocks.any { it.string("attachment_file_id").isNotEmpty() }) return null
        val image = blocks.lastOrNull { it.string("data").isNotEmpty() } ?: return null
        // The web leaves out text beside a screenshot.
        val text = blocks.map { it.string("text").ifEmpty { it.string("output") } }.filter { it.isNotEmpty() }.joinToString("\n")
        return toolMedia(image.string("mime_type").ifEmpty { "image/png" }, image.string("data"), "Screenshot", call).copy(text = text)
    }
    if (!optBoolean("is_media") || result !is JSONObject) return null
    val data = result.opt("data") as? String ?: return null
    val type = result.opt("mime_type") as? String ?: return null
    return toolMedia(type, data, null, call).copy(text = result.string("text"))
}

private fun toolMedia(mime: String, data: String, name: String?, call: String): ToolMedia {
    val type = mime.substringBefore(';').trim().lowercase().let { if (it == "image/jpg") "image/jpeg" else it }
    return ToolMedia(type, if (type.rasterImage) ChatAttachment(name, type, null, data, cacheKey = "$call#${data.length}") else null)
}

/** The result without its media, so that nothing parses, shows or copies the base64. */
internal fun JSONObject.resultWithoutMedia(): Payload {
    val result = optJSONObject("result") ?: return Payload("{}", false)
    val rest = JSONObject()
    for (key in result.keys()) if (key != "data") rest.put(key, result.get(key))
    return Payload(rest.toString(), false)
}
