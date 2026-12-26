package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.net.Uri
import android.webkit.MimeTypeMap
import android.webkit.ValueCallback
import android.webkit.WebChromeClient.FileChooserParams
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.OpenDocument
import androidx.activity.result.contract.ActivityResultContracts.OpenMultipleDocuments
import androidx.compose.runtime.Composable

/** The files a page asked for. The request outlives the screen, which a rotation or the app lock replaces. */
internal class PreviewFiles {
    class Pickers(val one: (Array<String>) -> Unit, val many: (Array<String>) -> Unit)

    // Null while no screen shows the page.
    var pickers: Pickers? = null
    private var waiting: ValueCallback<Array<Uri>>? = null

    fun ask(params: FileChooserParams, answer: ValueCallback<Array<Uri>>): Boolean {
        val open = when (params.mode) {
            FileChooserParams.MODE_OPEN -> pickers?.one
            FileChooserParams.MODE_OPEN_MULTIPLE -> pickers?.many
            else -> null
        } ?: return false
        // The page waits until each request has an answer.
        picked(emptyList())
        waiting = answer
        try {
            open(acceptedTypes(params.acceptTypes.asList(), MimeTypeMap.getSingleton()::getMimeTypeFromExtension))
        } catch (_: ActivityNotFoundException) {
            picked(emptyList())
        }
        return true
    }

    fun picked(files: List<Uri>) {
        waiting?.onReceiveValue(files.filter { it.scheme == ContentResolver.SCHEME_CONTENT }.toTypedArray().ifEmpty { null })
        waiting = null
    }
}

@Composable
internal fun rememberPreviewPickers(files: () -> PreviewFiles?): PreviewFiles.Pickers {
    val one = rememberLauncherForActivityResult(OpenDocument()) { files()?.picked(listOfNotNull(it)) }
    val many = rememberLauncherForActivityResult(OpenMultipleDocuments()) { files()?.picked(it) }
    return PreviewFiles.Pickers(one::launch, many::launch)
}

/** An `accept` attribute as media types. The picker shows every file when one entry has no known type. */
internal fun acceptedTypes(accept: List<String>, typeOf: (extension: String) -> String?): Array<String> {
    val entries = accept.flatMap { it.split(',') }.map { it.trim().lowercase() }.filter { it.isNotEmpty() }
    val types = entries.map { if (it.startsWith('.')) typeOf(it.drop(1)) else it.takeIf { '/' in it } }
    return if (types.isEmpty() || null in types) arrayOf("*/*") else types.filterNotNull().distinct().toTypedArray()
}
