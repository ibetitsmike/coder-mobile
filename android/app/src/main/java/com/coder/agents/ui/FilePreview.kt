package com.coder.agents.ui

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.media.MediaMetadataRetriever
import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.Os
import androidx.core.graphics.createBitmap
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.LocalFile
import com.coder.agents.conversation.pdf
import com.coder.agents.conversation.previewText
import com.coder.agents.conversation.rasterImage
import com.coder.agents.conversation.readBounded
import com.coder.agents.conversation.textSnippet
import com.coder.agents.conversation.video
import com.coder.agents.conversation.viewable
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal const val thumbnailEdge = 768
internal const val fullEdge = 2048

internal class FilePreview(val bytes: ByteArray? = null, val image: Bitmap? = null, val text: String? = null,
    val failure: AttachmentFailure? = null)

/** A file that cards, tiles and the viewer show. */
internal interface ViewerFile {
    val name: String?
    val highlighted: Boolean get() = false
    val media: String
    val badge: String
    /** Null when the file is already on the device. */
    val downloadName: String?
    /** The message to show from the viewer. Null when the file was opened in the chat itself. */
    val messageId: Long? get() = null
    /** Moves the text into the composer. Null when that is not possible. */
    val inline: ((String) -> Unit)?
    val expired: Boolean
    /** The small preview, when it needs no loading. */
    val cached: FilePreview?
    suspend fun preview(): FilePreview
    suspend fun load(): FilePreview
    suspend fun openVideo(cache: File): ParcelFileDescriptor
}

internal fun decodePreview(info: FileInfo, bytes: ByteArray, thumbnail: Boolean): FilePreview {
    val media = info.media
    val image = when {
        media.rasterImage -> MemoryAttachment(info, bytes).bitmap(if (thumbnail) thumbnailEdge else fullEdge, media)
        media.pdf && thumbnail -> pdfCover(bytes)
        else -> null
    }
    val text = if (!media.previewText) null else bytes.decodeToString().let { if (thumbnail) textSnippet(it) else it }
    return FilePreview(if (thumbnail) null else bytes, image, text)
}

// A PDF that cannot be drawn is still a file to download.
private fun pdfCover(bytes: ByteArray): Bitmap? = try {
    PdfPages(bytes).use { it.render(0, thumbnailEdge / 2) }
} catch (_: IOException) {
    null
} catch (_: SecurityException) {
    null
}

/** A draft's file on this device. */
internal class LocalViewerFile(private val source: LocalFile, private val info: FileInfo, override val badge: String,
    private val cache: File, override val inline: ((String) -> Unit)?) : ViewerFile {
    override val name get() = info.name
    override val media get() = info.media
    override val downloadName get() = null
    override val expired get() = false
    override val cached get() = null

    override suspend fun preview() = if (media.viewable) read(thumbnail = true) else FilePreview()
    override suspend fun load() = read(thumbnail = false)

    private suspend fun read(thumbnail: Boolean): FilePreview = withContext(Dispatchers.IO) {
        try {
            when {
                media.video -> FilePreview(image = if (thumbnail) openVideo(cache).use(::videoFrame) else null)
                source is ImageFile && media.rasterImage ->
                    FilePreview(image = source.bitmap(if (thumbnail) thumbnailEdge / 2 else fullEdge))
                else -> decodePreview(info, source.readBounded() ?: throw IOException(), thumbnail)
            }
        } catch (_: IOException) {
            unreadable()
        } catch (_: SecurityException) {
            unreadable()
        } catch (_: IllegalArgumentException) {
            unreadable()
        }
    }

    private fun unreadable() = FilePreview(failure = AttachmentFailure(media.rasterImage, expired = false))

    override suspend fun openVideo(cache: File): ParcelFileDescriptor = withContext(Dispatchers.IO) {
        (source as? AttachmentFile)?.descriptor()
            ?: (source as? SharedFile)?.let { ParcelFileDescriptor.open(it.file, ParcelFileDescriptor.MODE_READ_ONLY) }
            ?: privateFile(cache) { sink -> source.open().use { it.copyTo(sink) } }
    }
}

/** A draft's file that is only in the workspace. */
internal class WorkspaceViewerFile(override val name: String?, override val media: String, override val badge: String) : ViewerFile {
    override val downloadName get() = null
    override val inline get() = null
    override val expired get() = false
    override val cached get() = FilePreview()
    override suspend fun preview() = FilePreview()
    override suspend fun load() = FilePreview()
    override suspend fun openVideo(cache: File) = throw IOException()
}

/** A file only this process can open: its name is gone before the content arrives. */
internal suspend fun privateFile(cache: File, write: suspend (OutputStream) -> Unit): ParcelFileDescriptor {
    val file = File.createTempFile("preview", null, cache)
    return file.inputStream().use { source ->
        file.outputStream().use { sink ->
            if (!file.delete()) throw IOException()
            write(sink)
        }
        ParcelFileDescriptor.dup(source.fd)
    }
}

private fun videoFrame(file: ParcelFileDescriptor): Bitmap? = try {
    MediaMetadataRetriever().use {
        it.setDataSource(file.fileDescriptor)
        it.getScaledFrameAtTime(-1, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, thumbnailEdge / 2, thumbnailEdge / 2)
    }
} catch (_: RuntimeException) {
    null
}

/** Draws the pages of a PDF from memory. The platform allows one open page at a time. */
internal class PdfPages(bytes: ByteArray) : AutoCloseable {
    private val renderer: PdfRenderer
    private var closed = false
    val count: Int

    init {
        val memory = try {
            Os.memfd_create("pdf", 0)
        } catch (error: ErrnoException) {
            throw IOException(error)
        }
        try {
            FileOutputStream(memory).write(bytes)
            renderer = PdfRenderer(ParcelFileDescriptor.dup(memory))
        } finally {
            Os.close(memory)
        }
        count = renderer.pageCount
    }

    @Synchronized
    fun render(index: Int, width: Int): Bitmap? {
        if (closed || index >= count) return null
        return renderer.openPage(index).use { page ->
            val height = width.toDouble() * page.height / page.width
            val scale = minOf(1.0, sqrt(6_000_000 / (width * height)))
            val bitmap = createBitmap((width * scale).roundToInt().coerceAtLeast(1), (height * scale).roundToInt().coerceAtLeast(1))
            bitmap.eraseColor(Color.WHITE)
            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            bitmap
        }
    }

    @Synchronized
    override fun close() {
        closed = true
        renderer.close()
    }
}
