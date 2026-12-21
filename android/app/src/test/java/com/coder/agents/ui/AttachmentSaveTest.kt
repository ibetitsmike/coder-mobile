package com.coder.agents.ui

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.OutputStream
import org.junit.Assert.*
import org.junit.Test

class AttachmentSaveTest {
    private val bytes = byteArrayOf(0, 13, 10, -128, -1)
    private val save = AttachmentSave("example.bin", bytes)

    @Test fun `truncate the selected document and close it after writing exact bytes`() {
        var closed = false
        val stream = object : ByteArrayOutputStream() {
            override fun close() { closed = true }
        }
        assertTrue(save.write("content") { mode ->
            assertEquals("wt", mode)
            stream
        })
        assertArrayEquals(bytes, stream.toByteArray())
        assertTrue(closed)
    }

    @Test fun `only a content destination can open a stream`() {
        for (scheme in listOf(null, "file", "https", "android.resource")) {
            assertFalse(save.write(scheme) { throw AssertionError("not a picker document") })
        }
    }

    @Test fun `missing stream revoked grant and late errors do not report a saved file`() {
        assertFalse(save.write("content") { null })
        assertFalse(save.write("content") { throw SecurityException() })
        var closed = false
        val failing = object : OutputStream() {
            override fun write(b: Int) { throw IOException() }
            override fun close() { closed = true }
        }
        assertFalse(save.write("content") { failing })
        assertTrue(closed)
        val late = object : ByteArrayOutputStream() {
            override fun close() { throw IOException() }
        }
        assertFalse(save.write("content") { late })
    }
}
