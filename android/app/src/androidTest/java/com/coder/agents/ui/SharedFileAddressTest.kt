package com.coder.agents.ui

import androidx.core.content.FileProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.coder.agents.newShareFile
import com.coder.agents.workspaceShareDirectory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

class SharedFileAddressTest {
    @Test fun `same file name gets a new share address`() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val root = workspaceShareDirectory(context)
        val first = newShareFile(root, "same.txt").apply {
            parentFile?.mkdirs()
            writeText("first")
        }
        val second = newShareFile(root, "same.txt").apply {
            parentFile?.mkdirs()
            writeText("second")
        }
        try {
            assertEquals("same.txt", first.name)
            assertEquals("same.txt", second.name)
            assertNotEquals(first.parentFile, second.parentFile)
            val firstUri = FileProvider.getUriForFile(context, "${context.packageName}.camera", first)
            val secondUri = FileProvider.getUriForFile(context, "${context.packageName}.camera", second)
            assertNotEquals(firstUri, secondUri)
        } finally {
            first.parentFile?.deleteRecursively()
            second.parentFile?.deleteRecursively()
            root.delete()
        }
    }
}
