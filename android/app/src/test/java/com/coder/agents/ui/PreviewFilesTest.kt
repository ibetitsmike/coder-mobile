package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Test

class PreviewFilesTest {
    private fun types(vararg accept: String) =
        acceptedTypes(accept.asList()) { mapOf("pdf" to "application/pdf", "jpg" to "image/jpeg")[it] }.toList()

    @Test fun `the picker gets the accepted media types`() {
        assertEquals(listOf("image/*", "application/pdf"), types("image/*", ".pdf"))
        assertEquals(listOf("image/jpeg", "application/pdf"), types("image/jpeg, .JPG,.pdf"))
    }

    @Test fun `without a complete list of types the picker shows every file`() {
        assertEquals(listOf("*/*"), types())
        assertEquals(listOf("*/*"), types(""))
        assertEquals("A file with an unknown extension must stay selectable", listOf("*/*"), types("image/*", ".unknown"))
        assertEquals(listOf("*/*"), types("image"))
    }
}
