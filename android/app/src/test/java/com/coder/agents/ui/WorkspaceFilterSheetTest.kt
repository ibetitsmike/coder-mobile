package com.coder.agents.ui

import com.coder.agents.auth.HttpFailure
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WorkspaceFilterSheetTest {
    @Test fun `an invalid query says what is wrong with it`() {
        assertEquals("Query param \"x\" is not valid\nBad status", queryValidationMessage(HttpFailure(400, "Invalid workspace search query.",
            detail = "ignored", fields = linkedMapOf("x" to "Query param \"x\" is not valid", "blank" to " ", "status" to "Bad status"))))
        assertEquals("detail", queryValidationMessage(HttpFailure(400, "Invalid", detail = "detail")))
        assertNull(queryValidationMessage(HttpFailure(400, "Invalid")))
        assertNull(queryValidationMessage(HttpFailure(500, "Broken", detail = "detail")))
        assertNull(queryValidationMessage(IOException()))
    }
}
