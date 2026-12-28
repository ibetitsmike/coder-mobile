package com.coder.agents.feedback

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import androidx.core.net.toUri
import com.coder.agents.BuildConfig
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal data class FeedbackFacts(
    val version: String,
    val commit: String,
    val android: String,
    val device: String,
)

internal fun feedbackFacts(): FeedbackFacts = FeedbackFacts(
    version = "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
    commit = BuildConfig.COMMIT,
    android = "${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
    device = deviceName(Build.MANUFACTURER, Build.MODEL),
)

internal fun deviceName(manufacturer: String, model: String): String =
    if (model.startsWith(manufacturer, ignoreCase = true)) model else "$manufacturer $model"

internal fun feedbackFactLines(facts: FeedbackFacts): List<String> = buildList {
    add("Version: ${facts.version}")
    if (facts.commit.isNotEmpty()) add("Commit: ${facts.commit}")
    add("Android: ${facts.android}")
    add("Device: ${facts.device}")
}

internal fun feedbackBody(text: String, facts: FeedbackFacts): String =
    (listOf(text.trim(), "", "--") + feedbackFactLines(facts)).joinToString("\n")

internal fun feedbackMail(address: String, subject: String, body: String, picture: Uri?): Intent {
    if (picture == null) return Intent(Intent.ACTION_SENDTO, "mailto:$address".toUri())
        .putExtra(Intent.EXTRA_EMAIL, arrayOf(address))
        .putExtra(Intent.EXTRA_SUBJECT, subject)
        .putExtra(Intent.EXTRA_TEXT, body)
    // Android also applies the type to the selector, and no mail app declares mailto: with a type.
    return Intent(Intent.ACTION_SEND)
        .putExtra(Intent.EXTRA_EMAIL, arrayOf(address))
        .putExtra(Intent.EXTRA_SUBJECT, subject)
        .putExtra(Intent.EXTRA_TEXT, body)
        .putExtra(Intent.EXTRA_STREAM, picture)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        .apply {
            clipData = ClipData.newRawUri("feedback", picture)
            selector = Intent(Intent.ACTION_SENDTO, "mailto:".toUri())
        }
}

private const val feedbackPictureMaxAge = 24 * 60 * 60 * 1000L

internal fun deleteOldPictures(directory: File, keep: File?, now: Long) {
    val kept = keep?.canonicalFile
    val keptFolder = kept?.parentFile?.canonicalFile
    val oldest = now - feedbackPictureMaxAge
    directory.listFiles().orEmpty()
        .filter { it.isDirectory && it.lastModified() < oldest }
        .forEach { folder ->
            val path = folder.canonicalFile
            if (path != kept && path != keptFolder) folder.deleteRecursively()
        }
}

internal suspend fun Context.feedbackPicture(source: Uri): File {
    val directory = File(cacheDir, "feedback")
    var folder: File? = null
    var completed = false
    try {
        val file = withContext(Dispatchers.IO) {
            if (!directory.isDirectory && !directory.mkdirs()) {
                throw IOException("Could not create feedback pictures")
            }
            val created = File(directory, UUID.randomUUID().toString())
            folder = created
            if (!created.mkdirs() && !created.isDirectory) {
                throw IOException("Could not create feedback picture folder")
            }
            val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, source)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val scale = minOf(1.0, 2048.0 / maxOf(info.size.width, info.size.height, 1))
                decoder.setTargetSize(
                    (info.size.width * scale).roundToInt().coerceAtLeast(1),
                    (info.size.height * scale).roundToInt().coerceAtLeast(1),
                )
            }
            try {
                val file = File(created, "screenshot.jpg")
                FileOutputStream(file).use { output ->
                    if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 90, output)) {
                        throw IOException("Could not write feedback picture")
                    }
                }
                file
            } finally {
                bitmap.recycle()
            }
        }
        completed = true
        return file
    } finally {
        if (!completed) folder?.deleteRecursively()
    }
}
