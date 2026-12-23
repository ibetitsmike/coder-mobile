package com.coder.agents.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

class MarkdownRepairTest {
    @Test fun streamedBlocksKeepTheEscapesOfTheBundledScript() = runBlocking {
        val engine = MarkdownEngine(InstrumentationRegistry.getInstrumentation().targetContext)
        try {
            val text = "- >10 requests\n- >= 5 errors\n\nNext **20~25** and 30~35.\n\n```\n- >10 a~b\n```\n\n1. > 3 more\n\nLast\n\nMore"
            assertNotEquals(text, engine.repair(text))
            val stream = MarkdownStream(SpanStyle(), Color.Blue, null, preserveBreaks = false)
            for (end in 1..text.length) {
                val prefix = text.substring(0, end)
                val full = formatMarkdown(engine.repair(prefix), SpanStyle(), Color.Blue, streaming = true)
                assertEquals(prefix, full, stream.render(prefix, engine::repair))
            }
        } finally {
            engine.close()
        }
    }
}
