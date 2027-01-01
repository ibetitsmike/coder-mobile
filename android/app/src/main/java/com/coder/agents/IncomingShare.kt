package com.coder.agents

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.os.storage.StorageManager
import com.coder.agents.auth.credentialFileName
import com.coder.agents.conversation.DraftFile
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.chatFileLimit
import com.coder.agents.conversation.rasterImage
import com.coder.agents.conversation.routesToWorkspace
import com.coder.agents.ui.AttachmentFile
import com.coder.agents.ui.SharedFile
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl

/** As in iOS's share sheet: this many pictures, and this many other files. The message for more names it. */
private const val sharedFileLimit = 10
private const val sharedCopyBlock = 64 * 1024
private const val sharedCopyFreeAfter = 100L * 1024 * 1024
private const val sharedCopyFreeInterval = 1024L * 1024
private const val sharedCopyMinFree = 1024L * 1024 * 1024

internal fun Intent.sharedContent(): IncomingShare? {
    if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
    return try {
        val text = sharedText(getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty(), getStringExtra(Intent.EXTRA_SUBJECT))
        val files = if (action == Intent.ACTION_SEND) listOfNotNull(getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
            else getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        if (text.isBlank() && files.isEmpty() || files.any { it.scheme != ContentResolver.SCHEME_CONTENT }) null
        else IncomingShare(text, files, getStringExtra(Intent.EXTRA_SHORTCUT_ID))
    } catch (_: RuntimeException) {
        null
    }
}

/** A shared page is its link, below its title. */
internal fun sharedText(text: String, title: String?): String {
    val link = text.trim()
    val page = (link.startsWith("https://") || link.startsWith("http://")) && link.none(Char::isWhitespace)
    return if (page && !title.isNullOrBlank() && title.trim() != link) "${title.trim()}\n$link" else text
}

/** [shortcut] names the chat picked in the share sheet, and [chat] is that chat if this app offered it. */
internal class IncomingShare(val text: String, private val uris: List<Uri>, val shortcut: String? = null,
    val chat: HomeChat? = null) : AppEntry {
    fun into(chat: HomeChat?) = IncomingShare(text, uris, shortcut, chat)

    val tooMany: Boolean get() = uris.size > 2 * sharedFileLimit

    /** Copies the files, which the other app only lends. Null when one cannot be read. */
    suspend fun files(context: Context): List<DraftFile>? = withContext(Dispatchers.IO) {
        val copies = mutableListOf<DraftFile>()
        val directory = sharedFiles(context)
        val storage = context.getSystemService(StorageManager::class.java)
        var copied = 0L
        var done = false
        try {
            for (uri in uris) {
                ensureActive()
                // The camera's files are this app's own, which another app must not name.
                if (uri.authority?.startsWith(context.packageName) == true) return@withContext null
                val permission = context.checkUriPermission(uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                if (permission != PackageManager.PERMISSION_GRANTED) return@withContext null
                val (draft, bytes) = AttachmentFile(context.contentResolver, uri).copyInto(directory, copied, storage)
                copied += bytes
                copies += draft
            }
            done = true
            copies
        } catch (e: CancellationException) {
            throw e
        } catch (_: IOException) {
            null
        } catch (_: RuntimeException) {
            null
        } finally {
            if (!done) copies.forEach { (it.source as? SharedFile)?.file?.delete() }
        }
    }
}

private fun sharedFiles(context: Context) = File(context.cacheDir, "shared")

internal fun shareDirectoryName(origin: HttpUrl?): String =
    origin?.let { credentialFileName(it.toString()) } ?: "none"

internal fun workspaceShareDirectory(context: Context, origin: HttpUrl?) =
    File(File(context.cacheDir, "files"), shareDirectoryName(origin))

internal fun logShareDirectory(context: Context, origin: HttpUrl?) =
    File(File(context.cacheDir, "logs"), shareDirectoryName(origin))

internal fun attachmentShareDirectory(context: Context, origin: HttpUrl?) =
    File(File(context.cacheDir, "attachments"), shareDirectoryName(origin))

internal fun newShareFile(root: File, name: String): File =
    File(File(root, UUID.randomUUID().toString()), name)

internal fun discardActiveDraftFiles(context: Context) {
    sharedFiles(context).deleteRecursively()
    File(context.cacheDir, "camera").deleteRecursively()
}

/** No draft keeps a local file past the process that shared it. */
internal fun discardOldShares(context: Context) {
    sharedFiles(context).deleteRecursively()
    File(context.cacheDir, "files").deleteRecursively()
    File(context.cacheDir, "logs").deleteRecursively()
    File(context.cacheDir, "attachments").deleteRecursively()
}

private suspend fun AttachmentFile.copyInto(
    directory: File,
    before: Long,
    storage: StorageManager,
): Pair<DraftFile, Long> {
    val info = describe()
    directory.mkdirs()
    val file = File(directory, UUID.randomUUID().toString())
    try {
        val copied = open().use { input -> file.outputStream().use { output ->
            copyShared(input, output, before) {
                storage.getAllocatableBytes(storage.getUuidForPath(directory))
            }
        } }
        val shared = SharedFile(file, info.copy(size = file.length()))
        // A picture that a chat does not take becomes one that it does, not a file for the workspace.
        val draft = if (!info.media.rasterImage || !info.media.routesToWorkspace) {
            DraftFile(shared, shared.info, deferred = true)
        } else {
            val converted = shared.resize(chatFileLimit) ?: throw IOException()
            file.writeBytes(converted)
            val picture = SharedFile(file, FileInfo(info.name.substringBeforeLast('.') + ".webp", "image/webp", converted.size.toLong()))
            DraftFile(picture, picture.info, deferred = true)
        }
        return draft to copied
    } catch (e: Exception) {
        file.delete()
        throw e
    }
}

internal suspend fun copyShared(
    input: InputStream,
    output: OutputStream,
    before: Long,
    free: () -> Long,
): Long {
    val buffer = ByteArray(sharedCopyBlock)
    var copied = 0L
    var nextFreeCheck = maxOf(sharedCopyFreeAfter, before)
    while (true) {
        currentCoroutineContext().ensureActive()
        val count = input.read(buffer)
        if (count < 0) return copied
        output.write(buffer, 0, count)
        copied += count
        val total = before + copied
        while (total > nextFreeCheck) {
            if (free() < sharedCopyMinFree) throw IOException()
            nextFreeCheck += sharedCopyFreeInterval
        }
    }
}

internal fun List<DraftFile>.sharesTooMany(): Boolean {
    val pictures = count { it.info?.media?.rasterImage == true }
    return pictures > sharedFileLimit || size - pictures > sharedFileLimit
}
