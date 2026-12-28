package com.coder.agents.feedback

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedbackTest {
    private val facts = FeedbackFacts(
        version = "1.2.3 (4)",
        commit = "abc1234",
        android = "16 (API 36)",
        device = "Example Phone",
    )

    @Test fun `body has exactly the trimmed text separator and fact lines`() {
        assertEquals(
            "Hello there.\n\n--\nVersion: 1.2.3 (4)\nCommit: abc1234\nAndroid: 16 (API 36)\nDevice: Example Phone",
            feedbackBody("  Hello there.  ", facts),
        )
    }

    @Test fun `an empty commit has no line and nothing else is added`() {
        assertEquals(
            "Hello there.\n\n--\nVersion: 1.2.3 (4)\nAndroid: 16 (API 36)\nDevice: Example Phone",
            feedbackBody("Hello there.", facts.copy(commit = "")),
        )
    }

    @Test fun `old pictures are removed without touching newer or kept pictures`() {
        val now = 1_700_000_000_000L
        val directory = Files.createTempDirectory("feedback-test").toFile()
        try {
            fun pictureFolder(name: String, age: Long): File = File(directory, name).apply {
                mkdirs()
                File(this, "screenshot.jpg").writeText(name)
                setLastModified(now - age)
            }
            val older = pictureFolder("older", 25 * 60 * 60 * 1000L)
            val newer = pictureFolder("newer", 60 * 60 * 1000L)
            val kept = pictureFolder("kept", 25 * 60 * 60 * 1000L)
            val keptPicture = File(kept, "screenshot.jpg")

            deleteOldPictures(directory, keptPicture, now)

            assertFalse(older.exists())
            assertTrue(newer.isDirectory)
            assertTrue(keptPicture.isFile)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test fun `manufacturer is not repeated when the model starts with it`() {
        assertEquals("Google Pixel", deviceName("Google", "Google Pixel"))
        assertEquals("Google Pixel", deviceName("google", "Google Pixel"))
        assertEquals("Samsung Galaxy", deviceName("Samsung", "Galaxy"))
    }
}
