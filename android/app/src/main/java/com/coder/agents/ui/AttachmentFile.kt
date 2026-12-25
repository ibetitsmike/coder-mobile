package com.coder.agents.ui

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.setValue
import androidx.core.graphics.scale
import com.coder.agents.conversation.DraftFile
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.LocalFile
import com.coder.agents.conversation.chatFileLimit
import com.coder.agents.conversation.rasterImage
import com.coder.agents.conversation.readBounded
import com.coder.agents.conversation.routesToWorkspace
import com.coder.agents.conversation.uploadName
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import kotlin.math.roundToInt
import kotlin.math.sqrt

internal class ClipTransfer(private var pending: Int, private val release: () -> Unit) {
    private var remaining = chatFileLimit

    @Synchronized
    fun capture(source: LocalFile, info: FileInfo): MemoryAttachment? {
        if (remaining == 0 || (info.size ?: 0) > remaining) return null
        val bytes = source.readBounded(remaining) ?: return null
        remaining -= bytes.size
        if (--pending == 0) release()
        return MemoryAttachment(info.copy(size = bytes.size.toLong()), bytes)
    }
}

internal class AttachmentFile(
    private val resolver: ContentResolver,
    private val uri: Uri,
    private val clip: ClipTransfer? = null,
) : ImageFile() {
    init { require(uri.scheme == ContentResolver.SCHEME_CONTENT) }

    @Volatile private var snapshot: MemoryAttachment? = null

    override fun open(): InputStream = snapshot?.open() ?: resolver.openInputStream(uri) ?: throw IOException()

    // Null once the content is only in memory.
    fun descriptor(): ParcelFileDescriptor? = if (snapshot != null) null else try {
        resolver.openFileDescriptor(uri, "r")
    } catch (error: RuntimeException) {
        throw IOException(error)
    }

    @Synchronized
    override fun describe(): FileInfo = try {
        snapshot?.info ?: loadInfo()
    } catch (error: RuntimeException) {
        throw IOException(error)
    }

    private fun loadInfo(): FileInfo {
        val info = metadata()
        snapshot = clip?.capture(this, info)
        return snapshot?.info ?: info
    }

    private fun metadata(): FileInfo {
        val media = resolver.getType(uri).orEmpty().lowercase()
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        resolver.query(uri, columns, null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val name = cursor.getColumnIndex(columns[0]).takeIf { it >= 0 }?.let(cursor::getString)
                val size = cursor.getColumnIndex(columns[1]).takeIf { it >= 0 && !cursor.isNull(it) }?.let(cursor::getLong)
                return FileInfo(uploadName(name.orEmpty()), media, size)
            }
        }
        return FileInfo("file", media)
    }

    override fun imageSource(): ImageDecoder.Source = snapshot?.imageSource() ?: ImageDecoder.createSource(resolver, uri)
}

internal class MemoryAttachment(val info: FileInfo, val bytes: ByteArray) : ImageFile() {
    override fun describe() = info
    override fun open() = bytes.inputStream()
    public override fun imageSource(): ImageDecoder.Source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
}

/** A copy of a file that another app shared. It stays until the app starts again. */
internal class SharedFile(val file: File, val info: FileInfo) : ImageFile() {
    override fun describe() = info
    override fun open(): InputStream = file.inputStream()
    override fun imageSource(): ImageDecoder.Source = ImageDecoder.createSource(file)
}

internal fun List<DraftFile>.sharedBytes() = sumOf { (it.source as? MemoryAttachment)?.bytes?.size ?: 0 }

internal fun AttachmentFile.snapshotImage(remaining: Int): DraftFile? {
    val info = describe()
    if (!info.media.rasterImage || remaining <= 0 || (info.size ?: 0) > remaining) return null
    val bytes = readBounded(remaining) ?: return null
    val image = MemoryAttachment(info.copy(size = bytes.size.toLong()), bytes)
    val source = if (info.media.routesToWorkspace) {
        val converted = image.resize(remaining) ?: return null
        MemoryAttachment(FileInfo(info.name.substringBeforeLast('.') + ".webp", "image/webp", converted.size.toLong()), converted)
    } else {
        image.bitmap(128, info.media).recycle()
        image
    }
    return DraftFile(source, source.describe(), deferred = true)
}

internal abstract class ImageFile : LocalFile {
    override var sent by mutableLongStateOf(0)

    protected abstract fun imageSource(): ImageDecoder.Source

    fun bitmap(edge: Int, expected: String? = null): Bitmap = ImageDecoder.decodeBitmap(imageSource()) { decoder, info, _ ->
        require(expected == null || info.mimeType == expected)
        val width = info.size.width
        val height = info.size.height
        val scale = minOf(1.0, edge.toDouble() / maxOf(width, height), sqrt(4_194_304.0 / width / height))
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        decoder.setTargetSize((width * scale).roundToInt().coerceAtLeast(1), (height * scale).roundToInt().coerceAtLeast(1))
    }

    override fun resize(budget: Int): ByteArray? {
        var bitmap = bitmap(8192)
        try {
            val buffer = ByteArrayOutputStream()
            for (attempt in 0..8) {
                buffer.reset()
                val quality = if (attempt == 8) 70 else 85
                if (bitmap.compress(Bitmap.CompressFormat.WEBP_LOSSY, quality, buffer) && buffer.size() <= budget) {
                    return buffer.toByteArray()
                }
                if (attempt == 8 || minOf(bitmap.width, bitmap.height) <= 1) break
                val scaled = bitmap.scale((bitmap.width * 0.8).roundToInt(), (bitmap.height * 0.8).roundToInt(), true)
                if (scaled !== bitmap) bitmap.recycle()
                bitmap = scaled
            }
            return null
        } finally {
            bitmap.recycle()
        }
    }
}
