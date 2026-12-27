package com.coder.agents.ui

import com.coder.agents.R
import com.coder.agents.conversation.chatFileLimit
import com.coder.agents.files.FileEnd
import com.coder.agents.files.FileEntry
import com.coder.agents.files.FileFailure
import com.coder.agents.files.FileKind
import com.coder.agents.files.FileTooLarge
import java.io.File
import java.io.IOException
import kotlinx.coroutines.test.runTest
import okio.ByteString
import okio.ByteString.Companion.encodeUtf8
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class WorkspaceFileTest {
    private fun entry(name: String = "file.txt", size: Long = 0, link: Boolean = false) =
        FileEntry(name.encodeUtf8(), FileKind.File, link, size, 0)

    private fun file(
        path: String = "/work/file.txt",
        entry: FileEntry = entry(),
        read: suspend (ByteString, Int) -> ByteArray = { _, _ -> byteArrayOf() },
    ) = WorkspaceFile(path.encodeUtf8(), entry, read)

    @Test fun `media and badges follow the final name ending`() {
        val types = listOf(
            "png" to "image/png", "jpg" to "image/jpeg", "jpeg" to "image/jpeg",
            "gif" to "image/gif", "webp" to "image/webp", "bmp" to "image/bmp", "heic" to "image/heic",
            "md" to "text/markdown", "markdown" to "text/markdown", "svg" to "text/plain",
            "txt" to "text/plain", "bin" to "text/plain",
        )
        for ((ending, media) in types) {
            val file = file("/work/name.${ending.uppercase()}")
            assertEquals(media, file.media)
            assertEquals(ending.uppercase(), file.badge)
        }
        val withoutEnding = file("/work/README")
        assertEquals("text/plain", withoutEnding.media)
        assertEquals("", withoutEnding.badge)
    }

    @Test fun `name uses the last path part and viewer defaults`() {
        val file = file("/work/folder/one\u202etxt", entry("different.txt"))
        assertEquals("one\uFFFDtxt", file.name)
        assertTrue(file.highlighted)
        assertNull(file.inline)
        assertNull(file.cached)
        assertNull(file.downloadName)
        assertFalse(file.expired)
    }

    @Test fun `text and zero byte files produce their preview kinds`() = runTest {
        val textBytes = "hello".encodeToByteArray()
        val text = file(read = { _, _ -> textBytes }).load()
        assertArrayEquals(textBytes, text.bytes)
        assertEquals("hello", text.text)
        assertNull(text.failure)

        val binaryBytes = byteArrayOf(65, 0, 66)
        val binary = file(read = { _, _ -> binaryBytes }).load()
        assertArrayEquals(binaryBytes, binary.bytes)
        assertNull(binary.text)
        assertNull(binary.failure)

        assertEquals("hello", file(read = { _, _ -> textBytes }).preview().text)
    }

    @Test fun `the size limit is checked before reading and links still read`() = runTest {
        var atLimitCalls = 0
        val atLimit = file(entry = entry(size = chatFileLimit.toLong()), read = { _, limit ->
            atLimitCalls++
            assertEquals(chatFileLimit, limit)
            "x".encodeToByteArray()
        })
        assertEquals("x", atLimit.load().text)
        assertEquals(1, atLimitCalls)

        var largeCalls = 0
        val large = file(entry = entry(size = chatFileLimit.toLong() + 1), read = { _, _ ->
            largeCalls++
            byteArrayOf()
        })
        val largeResult = large.load()
        assertEquals(0, largeCalls)
        assertEquals(R.string.files_file_too_large, largeResult.failure?.message)
        assertEquals(R.string.files_file_too_large, largeResult.failure?.label)
        assertFalse(largeResult.failure!!.retryable)

        var linkCalls = 0
        val linked = file(entry = entry(size = chatFileLimit.toLong() + 1, link = true), read = { _, _ ->
            linkCalls++
            "linked".encodeToByteArray()
        })
        assertEquals("linked", linked.load().text)
        assertEquals(1, linkCalls)
    }

    @Test fun `read failures have workspace messages and retry rules`() = runTest {
        val tooLarge = file(read = { _, _ -> throw FileTooLarge(1) }).load()
        assertEquals(R.string.files_file_too_large, tooLarge.failure?.message)
        assertEquals(R.string.files_file_too_large, tooLarge.failure?.label)
        assertFalse(tooLarge.failure!!.retryable)

        val gone = file(read = { _, _ -> throw FileFailure(FileEnd.Gone, "") }).load()
        assertEquals(R.string.files_file_gone, gone.failure?.message)
        assertEquals(R.string.files_file_gone, gone.failure?.label)
        assertFalse(gone.failure!!.retryable)

        val denied = file(read = { _, _ -> throw FileFailure(FileEnd.Denied, "") }).load()
        assertEquals(R.string.files_file_denied, denied.failure?.message)
        assertEquals(R.string.files_file_denied, denied.failure?.label)
        assertFalse(denied.failure!!.retryable)

        val other = file(read = { _, _ -> throw FileFailure(FileEnd.Failed, "detail") }).load()
        assertEquals(R.string.attach_load_failed, other.failure?.label)
        assertTrue(other.failure!!.retryable)

        val io = file(read = { _, _ -> throw IOException("failed") }).load()
        assertEquals(R.string.attach_load_failed, io.failure?.label)
        assertTrue(io.failure!!.retryable)
    }

    @Test fun `an undecodable picture uses the ordinary image failure`() = runTest {
        val result = file("/work/bad.png", entry("bad.png"), read = { _, _ -> byteArrayOf(1, 2, 3) }).load()
        assertEquals(R.string.attach_image_failed, result.failure?.label)
        assertTrue(result.failure!!.retryable)
    }

    @Test fun `video opening is unsupported`() = runTest {
        try {
            file("/work/movie.mp4").openVideo(File("unused"))
            fail("Expected IOException")
        } catch (_: IOException) {
        }
    }
}
