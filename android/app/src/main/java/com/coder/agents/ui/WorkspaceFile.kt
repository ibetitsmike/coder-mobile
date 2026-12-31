package com.coder.agents.ui

import android.os.ParcelFileDescriptor
import com.coder.agents.R
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.chatFileLimit
import com.coder.agents.conversation.rasterImage
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileEntry
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileTooLarge
import com.coder.agents.files.fileNameText
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okio.ByteString

internal class WorkspaceFile(
    internal val path: ByteString,
    private val entry: FileEntry,
    private val read: suspend (ByteString, Int) -> ByteArray,
) : ViewerFile {
    override val name: String = fileNameText(path.utf8().substringAfterLast('/'))
    private val ending = name.substringAfterLast('.', "").lowercase()
    private val hasEnding = name.lastIndexOf('.') > 0

    override val highlighted: Boolean get() = true
    override val media: String get() = if (!hasEnding) "text/plain" else when (ending) {
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "bmp" -> "image/bmp"
        "heic" -> "image/heic"
        "md", "markdown" -> "text/markdown"
        else -> "text/plain"
    }
    override val badge: String get() = if (hasEnding) ending.uppercase() else ""
    override val downloadName: String? get() = null
    override val inline: ((String) -> Unit)? get() = null
    override val expired: Boolean get() = false
    override val cached: FilePreview? get() = null

    override suspend fun preview(): FilePreview = load()

    override suspend fun load(): FilePreview {
        if (entry.size > chatFileLimit.toLong() && !entry.link) return failure(R.string.files_file_too_large)
        val bytes = try {
            read(path, chatFileLimit)
        } catch (_: FileTooLarge) {
            return failure(R.string.files_file_too_large)
        } catch (e: FileFailure) {
            return when (e.end) {
                FileEnd.Gone -> failure(R.string.files_file_gone)
                FileEnd.Denied -> failure(R.string.files_file_denied)
                else -> failure()
            }
        } catch (_: IOException) {
            return failure()
        } catch (_: SecurityException) {
            return failure()
        } catch (_: IllegalArgumentException) {
            return failure()
        }
        if (!media.rasterImage) {
            return withContext(Dispatchers.Default) {
                var binary = false
                for (index in 0 until bytes.size.coerceAtMost(8_000)) {
                    if (bytes[index] == 0.toByte()) {
                        binary = true
                        break
                    }
                }
                if (binary) FilePreview(bytes) else FilePreview(bytes, text = bytes.decodeToString())
            }
        }
        return try {
            withContext(Dispatchers.IO) {
                decodePreview(FileInfo(name, media), bytes, thumbnail = false)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failure()
        }
    }

    override suspend fun openVideo(cache: File): ParcelFileDescriptor = throw IOException()

    private fun failure(message: Int? = null) = FilePreview(
        failure = AttachmentFailure(media.rasterImage, expired = false, message = message),
    )
}
