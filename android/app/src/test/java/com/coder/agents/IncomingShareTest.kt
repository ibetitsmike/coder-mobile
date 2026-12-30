package com.coder.agents

import com.coder.agents.conversation.DraftFile
import com.coder.agents.conversation.FileInfo
import com.coder.agents.conversation.LocalFile
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class IncomingShareTest {
    @Test fun `share folder names are stable and deployment specific`() {
        val first = "https://first.invalid/".toHttpUrl()
        val second = "https://second.invalid/".toHttpUrl()
        assertEquals(shareDirectoryName(first), shareDirectoryName(first))
        assertNotEquals(shareDirectoryName(first), shareDirectoryName(second))
        assertEquals("none", shareDirectoryName(null))
    }

    @Test fun `a page keeps its title above the link`() {
        assertEquals("Coder\nhttps://coder.com/docs", sharedText(" https://coder.com/docs ", " Coder "))
        assertEquals("https://coder.com", sharedText("https://coder.com", null))
        assertEquals("https://coder.com", sharedText("https://coder.com", "https://coder.com"))
        assertEquals("See https://coder.com", sharedText("See https://coder.com", "Coder"))
        assertEquals("  plain text\n", sharedText("  plain text\n", "Note"))
        assertEquals("", sharedText("", "report.pdf"))
    }

    @Test fun `ten pictures and ten other files fit in one share`() {
        fun files(count: Int, media: String) = List(count) {
            DraftFile(object : LocalFile {
                override fun describe() = FileInfo("a", media)
                override fun open() = throw AssertionError()
            }, FileInfo("a", media), deferred = true)
        }
        assertFalse((files(10, "image/png") + files(10, "application/zip")).sharesTooMany())
        assertTrue(files(11, "image/png").sharesTooMany())
        assertTrue(files(11, "image/svg+xml").sharesTooMany())
    }

    @Test fun `an endless share stops after the free space threshold`() {
        val output = CountingOutput()
        assertThrows(IOException::class.java) {
            runBlocking { copyShared(GeneratedInput(), output, 0) { 0 } }
        }
        assertTrue(output.size >= 100L * 1024 * 1024)
        assertTrue(output.size < 102L * 1024 * 1024)
    }

    @Test fun `earlier files count toward the share threshold`() {
        val output = CountingOutput()
        assertThrows(IOException::class.java) {
            runBlocking { copyShared(GeneratedInput(), output, 99L * 1024 * 1024) { 0 } }
        }
        assertTrue(output.size < 2L * 1024 * 1024)
    }

    @Test fun `enough free space allows a larger share`() {
        val output = CountingOutput()
        val copied = runBlocking {
            copyShared(GeneratedInput(120L * 1024 * 1024), output, 0) { 2L * 1024 * 1024 * 1024 }
        }
        assertEquals(120L * 1024 * 1024, copied)
        assertEquals(copied, output.size)
    }

    @Test fun `the first ninety nine mebibytes need no free space check`() {
        val output = CountingOutput()
        var checks = 0
        val copied = runBlocking {
            copyShared(GeneratedInput(99L * 1024 * 1024), output, 0) {
                checks++
                0
            }
        }
        assertEquals(99L * 1024 * 1024, copied)
        assertEquals(copied, output.size)
        assertEquals(0, checks)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun `a cancelled copy ends`() = runTest {
        lateinit var job: Job
        val input = object : InputStream() {
            var reads = 0
            override fun read() = 0
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                if (++reads == 10) job.cancel()
                return length
            }
        }
        job = launch(start = CoroutineStart.LAZY) {
            copyShared(input, CountingOutput(), 0) { Long.MAX_VALUE }
        }
        job.start()
        runCurrent()
        job.join()
        assertTrue(job.isCancelled)
    }
}

private class GeneratedInput(size: Long? = null) : InputStream() {
    private var remaining = size

    override fun read(): Int {
        val left = remaining ?: return 'x'.code
        if (left <= 0) return -1
        remaining = left - 1
        return 'x'.code
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        val count = remaining?.let { minOf(length.toLong(), it).toInt() } ?: length
        if (count <= 0) return -1
        buffer.fill('x'.code.toByte(), offset, offset + count)
        remaining?.let { remaining = it - count }
        return count
    }
}

private class CountingOutput : OutputStream() {
    var size = 0L
        private set

    override fun write(value: Int) {
        size++
    }

    override fun write(buffer: ByteArray, offset: Int, length: Int) {
        size += length
    }
}
