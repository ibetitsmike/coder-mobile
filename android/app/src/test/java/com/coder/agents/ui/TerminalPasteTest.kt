package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Test

class TerminalPasteTest {
    @Test fun clipboardTextCannotEndThePaste() {
        assertEquals("a\u241b[201~\nb", pasteableText("a\u001b[201~\nb"))
        assertEquals("a\u241b201~\nb", pasteableText("a\u009b201~\nb"))
    }

    @Test fun otherTextStaysAsItIs() {
        val text = "if x:\r\n\tprint(\"é 🙂\")\n"
        assertEquals(text, pasteableText(text))
    }
}
