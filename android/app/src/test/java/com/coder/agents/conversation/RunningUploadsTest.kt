package com.coder.agents.conversation

import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class RunningUploadsTest {
    private var begun = 0
    private fun file(media: String = "application/zip", size: Long? = 200, sent: Long = 0) =
        DraftFile(object : LocalFile {
            override fun describe() = FileInfo("a", media, size)
            override fun open() = throw AssertionError()
            override var sent = sent
        }, FileInfo("a", media, size))

    @After fun reset() { RunningUploads.onBegin = {} }

    @Test fun `one job covers all files until the last one ends`() = runBlocking {
        RunningUploads.onBegin = { begun++ }
        val first = file()
        RunningUploads.track(listOf(first)) {
            RunningUploads.track(listOf(first)) { assertEquals(1, RunningUploads.files.value.size) }
            assertEquals(1, RunningUploads.files.value.size)
            RunningUploads.track(listOf(file())) { assertEquals(2, RunningUploads.files.value.size) }
        }
        assertEquals(1, begun)
        assertTrue(RunningUploads.files.value.isEmpty())
        assertTrue(runCatching { RunningUploads.track(listOf(first)) { error("failed") } }.isFailure)
        assertTrue(RunningUploads.files.value.isEmpty())
        assertEquals(2, begun)
        RunningUploads.track(emptyList()) { }
        assertEquals(2, begun)
    }

    @Test fun `the percentage counts only files that report their bytes`() = runBlocking {
        RunningUploads.track(listOf(file(sent = 100), file(size = 600, sent = 100), file(size = null), file("image/png", 50))) {
            assertEquals(25, RunningUploads.files.value.percent())
        }
        RunningUploads.track(listOf(file(size = null), file("image/png"))) { assertNull(RunningUploads.files.value.percent()) }
    }

    @Test fun `downloads and mixed transfers keep their kind and percentage`() = runBlocking {
        val download = object : RunningUpload {
            override val sent: Long = 50
            override val size: Long? = 100
            override val download: Boolean = true
        }
        RunningUploads.track(download) {
            assertEquals(TransferKind.Downloads, RunningUploads.files.value.kind)
            assertEquals(50, RunningUploads.files.value.percent())
            RunningUploads.track(listOf(file(sent = 50, size = 100))) {
                assertEquals(TransferKind.Both, RunningUploads.files.value.kind)
                assertEquals(50, RunningUploads.files.value.percent())
            }
            assertEquals(TransferKind.Downloads, RunningUploads.files.value.kind)
        }
        assertTrue(RunningUploads.files.value.isEmpty())
    }

    @Test fun `upload progress is read from the source`() = runBlocking {
        val draft = file(sent = 0, size = 100)
        val source = requireNotNull(draft.source)
        RunningUploads.track(listOf(draft)) {
            assertEquals(0, RunningUploads.files.value.percent())
            source.sent = 50
            assertEquals(50, RunningUploads.files.value.percent())
        }
    }
}
