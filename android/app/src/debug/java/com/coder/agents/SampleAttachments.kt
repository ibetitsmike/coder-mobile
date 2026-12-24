package com.coder.agents

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.pdf.PdfDocument
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.core.graphics.createBitmap
import com.coder.agents.auth.HttpFailure
import com.coder.agents.conversation.ChatAttachment
import com.coder.agents.conversation.ChatFiles
import com.coder.agents.conversation.MessageBlock
import com.coder.agents.conversation.WorkspaceUpload
import com.coder.agents.ui.ChatAttachments
import com.coder.agents.ui.LocalAttachmentDownload
import com.coder.agents.ui.TurnAttachments
import com.coder.agents.ui.UserAttachments
import com.coder.agents.ui.UserBubble
import com.coder.agents.ui.rememberFileOpener
import com.coder.agents.ui.rememberStoredFiles
import com.coder.agents.ui.theme.CoderTheme
import java.io.ByteArrayOutputStream
import java.io.OutputStream

internal object SampleFiles : ChatFiles {
    override suspend fun download(file: ChatAttachment): ByteArray = when (file.id) {
        "photo" -> picture(1600, 1000, 0xFF0EA5E9.toInt())
        "tall" -> picture(800, 1700, 0xFFF97316.toInt())
        "square" -> picture(900, 900, 0xFF22C55E.toInt())
        "report" -> report()
        "notes" -> "# Release notes\n\n- Attachments show a **preview**\n- A swipe opens the next file\n\n```sh\nmake test\n```\n".toByteArray()
        "log" -> List(400) { "2026-12-24T10:00:%02dZ worker[%03d] job finished in %d ms".format(it % 60, it, 40 + it * 7 % 90) }
            .joinToString("\n").toByteArray()
        null -> file.bytes { ByteArray(0) }
        else -> throw HttpFailure(404)
    }

    override suspend fun recording(id: String, target: OutputStream) = throw HttpFailure(404)

    private fun picture(width: Int, height: Int, color: Int): ByteArray {
        val bitmap = createBitmap(width, height)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = LinearGradient(0f, 0f, width.toFloat(), height.toFloat(), color, Color.BLACK, Shader.TileMode.CLAMP)
        val canvas = Canvas(bitmap)
        canvas.drawPaint(paint)
        paint.shader = null
        paint.color = Color.WHITE
        paint.textSize = 90f
        canvas.drawText("$width x $height", 60f, 140f, paint)
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }

    private fun report(): ByteArray {
        val document = PdfDocument()
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        for (number in 1..3) {
            val page = document.startPage(PdfDocument.PageInfo.Builder(595, 842, number).create())
            paint.textSize = 28f
            page.canvas.drawText("Quarterly report, page $number", 48f, 80f, paint)
            paint.textSize = 12f
            for (line in 0..40) page.canvas.drawText("Line ${line + 1}: builds finished faster than last quarter.", 48f, 120f + line * 17, paint)
            document.finishPage(page)
        }
        return ByteArrayOutputStream().also(document::writeTo).toByteArray().also { document.close() }
    }
}

private fun file(name: String, media: String, id: String) = MessageBlock.Reference("file", name, ChatAttachment(name, media, id))

private val sampleFiles = listOf(
    file("dashboard.png", "image/png", "photo"),
    file("report.pdf", "application/pdf", "report"),
    file("release-notes.md", "text/markdown", "notes"),
    file("worker.log", "text/plain", "log"),
    file("diagram.svg", "image/svg+xml", "svg"),
    file("gone.csv", "text/csv", "gone"),
)

@Composable
internal fun SampleAttachments(open: Boolean) = CompositionLocalProvider(LocalAttachmentDownload provides { _, _ -> }) {
    ChatAttachments(SampleFiles, emptySet()) {
        Column(Modifier.fillMaxSize().background(CoderTheme.colors.surfacePrimary).safeDrawingPadding()
            .verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            UserBubble("What changed in the dashboard?", editing = false)
            UserAttachments(sampleFiles)
            UserAttachments(listOf(file("dashboard.png", "image/png", "photo"), file("phone.png", "image/png", "tall"),
                file("icon.png", "image/png", "square"), MessageBlock.Reference("workspace-file-reference", "demo.mp4",
                    upload = WorkspaceUpload("demo.mp4", "/home/coder/uploads/demo.mp4", 18_400_000))))
            TurnAttachments((listOf(file("phone.png", "image/png", "tall")) + sampleFiles).mapNotNull { it.attachment })
        }
        val files = rememberStoredFiles(sampleFiles.mapNotNull { it.attachment })
        val opener = rememberFileOpener()
        if (open) LaunchedEffect(Unit) { opener(files, files[1]) }
    }
}
