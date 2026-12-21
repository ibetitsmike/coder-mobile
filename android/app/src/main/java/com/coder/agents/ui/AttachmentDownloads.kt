package com.coder.agents.ui

import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.CreateDocument
import androidx.compose.runtime.*
import androidx.compose.runtime.retain.retain
import androidx.compose.ui.platform.LocalContext
import com.coder.agents.R
import com.coder.agents.auth.Session
import com.coder.agents.conversation.unknownMedia
import java.io.IOException
import java.io.OutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal val LocalAttachmentDownload = compositionLocalOf<((String, ByteArray) -> Unit)?> { error("No download host") }

internal class AttachmentSave(val name: String, private val bytes: ByteArray) {
    fun write(scheme: String?, open: (String) -> OutputStream?): Boolean {
        if (scheme != ContentResolver.SCHEME_CONTENT) return false
        return try {
            val stream = open("wt") ?: return false
            stream.use { it.write(bytes) }
            true
        } catch (_: IOException) {
            false
        } catch (_: RuntimeException) {
            // A remote document provider can reject the URI or revoke the grant during the write.
            false
        }
    }
}

@Composable
internal fun AttachmentDownloads(session: Session, content: @Composable () -> Unit) = key(session) {
    val context = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    var pending by retain(session) { mutableStateOf<AttachmentSave?>(null) }
    fun failed(name: String) {
        Toast.makeText(context, context.getString(R.string.attach_download_failed, name), Toast.LENGTH_LONG).show()
    }
    val picker = rememberLauncherForActivityResult(CreateDocument(unknownMedia)) { uri ->
        val save = pending ?: return@rememberLauncherForActivityResult
        pending = null
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                save.write(uri.scheme) { mode -> context.contentResolver.openOutputStream(uri, mode) }
            }
            if (!saved) failed(save.name)
        }
    }
    val download: (String, ByteArray) -> Unit = { name, bytes ->
        if (pending == null) {
            pending = AttachmentSave(name, bytes)
            try {
                picker.launch(name)
            } catch (_: ActivityNotFoundException) {
                pending = null
                failed(name)
            }
        }
    }
    CompositionLocalProvider(LocalAttachmentDownload provides download.takeIf { pending == null }, content = content)
}
