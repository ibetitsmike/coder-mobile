package com.coder.agents

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import com.coder.agents.conversation.DraftFile
import com.coder.agents.conversation.chatFileLimit
import com.coder.agents.ui.AttachmentFile
import com.coder.agents.ui.sharedBytes
import com.coder.agents.ui.snapshotImage
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

internal fun Intent.sharedContent(): IncomingShare? {
    if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
    return try {
        val text = getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        val media = type?.lowercase() ?: return null
        if (action == Intent.ACTION_SEND && (media == "text/plain" || media == "text/uri-list")) {
            return if (text.isBlank()) null else IncomingShare(text, emptyList())
        }
        if (!media.startsWith("image/")) return null
        val images = if (action == Intent.ACTION_SEND) {
            listOfNotNull(getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
        } else getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        if (images.isEmpty() || images.any { it.scheme != ContentResolver.SCHEME_CONTENT }) return null
        IncomingShare(text, images)
    } catch (_: RuntimeException) {
        null
    }
}

internal class IncomingShare(val text: String, private val uris: List<Uri>) : AppEntry {
    suspend fun images(context: Context, files: List<DraftFile>): List<DraftFile>? = withContext(Dispatchers.IO) {
        var remaining = chatFileLimit - files.sharedBytes()
        try {
            uris.map { uri ->
                ensureActive()
                val permission = context.checkUriPermission(uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                if (permission != PackageManager.PERMISSION_GRANTED) return@withContext null
                val image = AttachmentFile(context.contentResolver, uri).snapshotImage(remaining) ?: return@withContext null
                remaining -= requireNotNull(image.info?.size).toInt()
                image
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: IOException) {
            null
        } catch (_: RuntimeException) {
            null
        }
    }
}
