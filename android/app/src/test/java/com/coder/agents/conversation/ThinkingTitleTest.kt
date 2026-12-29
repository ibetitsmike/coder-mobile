package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ThinkingTitleTest {
    private fun preview(text: String, streaming: Boolean = false) = thinkingTitle(text, streaming).preview
    private fun heading(text: String) = thinkingTitle(text, false).heading
    private fun body(text: String, streaming: Boolean = false) = thinkingTitle(text, streaming).body

    @Test fun `task previews normalize the marker only inside actual list items`() {
        assertEquals("3. [x] Build 4. [ ] Test 5. [X] literal",
            preview("3. [X] **Build**\n4. [ ] Test\n5. \\[X] literal", streaming = true))
        assertEquals("- [x] Done - [ ] Nested", preview("- [X] Done\r\n  - [ ] Nested"))
    }

    @Test fun `empty text keeps the default title`() {
        assertEquals(ThinkingTitle("  "), thinkingTitle("  ", false))
    }

    @Test fun `long text without a heading truncates into the preview`() {
        val text = "a".repeat(120) + " more"
        assertEquals("a".repeat(100) + "…", preview(text))
        assertEquals(text, body(text))
        assertEquals(null, heading(text))
    }

    @Test fun `preview length counts graphemes not code units`() {
        for (grapheme in listOf("\uD83D\uDE00", "e\u0301")) {
            val text = grapheme.repeat(101)
            assertEquals(grapheme.repeat(100) + "…", preview(text))
        }
    }

    @Test fun `cut source ends the preview with an ellipsis`() {
        val text = "[docs](https://example.com/" + "x".repeat(365) + ") then \uD83D\uDE00 more"
        assertEquals("docs then…", preview(text))
    }

    @Test fun `preview strips inline markdown`() {
        assertEquals(
            "Check the config in docs now.",
            preview("Check **the** `config` in [docs](https://example.com)\nnow."),
        )
    }

    @Test fun `previews the text the body renders`() {
        val cases = listOf(
            "This is **strong and *emphasized* text** now" to "This is strong and emphasized text now",
            "This is __strong and _emphasized_ text__ now" to "This is strong and emphasized text now",
            "See [docs](https://example.com/a_(b)) next" to "See docs next",
            "See ![docs](https://example.com/a_(b).png) next" to "See docs next",
            "Use [state](draft value) before updating" to "Use [state](draft value) before updating",
            "Check `Promise<User>`, `*args*`, 0 < n and n > 0 in user_id_field and APP__DB__URL"
                to "Check Promise<User>, *args*, 0 < n and n > 0 in user_id_field and APP__DB__URL",
            "Render <ComponentName prop={value} /> and keep \\*literal\\* stars"
                to "Render <ComponentName prop={value} /> and keep *literal* stars",
            "Use ``foo`bar``, x`` `y` ``z and ```a` as typed" to "Use foo`bar, x`y`z and ```a` as typed",
            "Compute 2 * n * m, then compare 2 ** 10 and 3 ** 5" to "Compute 2 * n * m, then compare 2 ** 10 and 3 ** 5",
        )
        for ((text, expected) in cases) assertEquals(expected, preview(text))
    }

    @Test fun `plain text becomes the preview without a heading`() {
        assertEquals("Let me think this through.", preview("Let me think this through."))
    }

    @Test fun `default title while a heading streams in`() {
        for (text in listOf("**Checking the co", "__Checking the co", "  \n###")) {
            assertEquals(ThinkingTitle(text), thinkingTitle(text, true))
        }
    }

    @Test fun `unclosed emphasis shows raw once streaming ends`() {
        assertEquals("**Checking the co", preview("**Checking the co"))
    }

    @Test fun `streaming hides unclosed inline markup in the preview`() {
        assertEquals("I should inspect", preview("I should **inspect", streaming = true))
    }

    @Test fun `streaming previews closed emphasis`() {
        assertEquals("Checking the co", preview("**Checking** the co", streaming = true))
    }

    @Test fun `first ATX heading becomes the title and leaves the body`() {
        val text = listOf("I need to inspect the configuration.", "", "### Configuring model settings", "The model has several options.").joinToString("\n")
        val title = thinkingTitle(text, false)
        assertEquals("configuring model settings", title.heading)
        assertEquals(listOf("I need to inspect the configuration.", "", "The model has several options.").joinToString("\n"), title.body)
    }

    @Test fun `body before the heading is preserved`() {
        val text = listOf("  I need to inspect the configuration.", "", "### Configuring model settings", "The model has several options.").joinToString("\n")
        val title = thinkingTitle(text, false)
        assertEquals("configuring model settings", title.heading)
        assertEquals(listOf("  I need to inspect the configuration.", "", "The model has several options.").joinToString("\n"), title.body)
    }

    @Test fun `leading header-like paragraph becomes the title`() {
        val text = "**Configuring model settings**\n\nI need to inspect the model configuration."
        val title = thinkingTitle(text, false)
        assertEquals("configuring model settings", title.heading)
        assertEquals("I need to inspect the model configuration.", title.body)
    }

    @Test fun `body only emphasized heading empties the body`() {
        val title = thinkingTitle("**Checking tool execution**", false)
        assertEquals("checking tool execution", title.heading)
        assertEquals("", title.body)
    }

    @Test fun `ordinary opening sentences stay in the body`() {
        val text = "I need to inspect the model configuration\n\nThe model has several options."
        assertEquals(
            "I need to inspect the model configuration The model has several options.",
            preview(text),
        )
        assertEquals(text, body(text))
    }

    @Test fun `setext heading becomes the title and leaves the body`() {
        val text = "Configuring model settings\n---\nThe model has several options."
        val title = thinkingTitle(text, false)
        assertEquals("configuring model settings", title.heading)
        assertEquals("The model has several options.", title.body)
    }

    @Test fun `setext underline too long to parse still yields the heading`() {
        val title = thinkingTitle("Title\n" + "-".repeat(399) + "\n\n## Next", false)
        assertEquals("title", title.heading)
        assertEquals("## Next", title.body)
    }

    @Test fun `list items are not headings`() {
        assertEquals("- Leap years are divisible by 4 -", preview("- Leap years are divisible by 4\n-"))
        assertEquals("1. First step 2. Second step", preview("1. First step\n\n2. Second step"))
    }

    @Test fun `task states survive the preview`() {
        assertEquals("- [ ] Verify migration - [x] Run tests", preview("- [ ] Verify migration\n- [x] Run tests"))
    }

    @Test fun `footnote reference and definition are retained`() {
        assertEquals("Compare A[^1]B first. note", preview("Compare A[^1]B first.\n\n[^1]: note"))
    }

    @Test fun `first heading too long to parse falls back to the preview`() {
        val expected = "Plan " + "step ".repeat(19).trimEnd() + "…"
        assertEquals(expected, preview("# Plan " + "step ".repeat(100) + "\n\n## Next"))
        assertEquals(expected, preview("Plan " + "step ".repeat(100) + "\n---\n\n## Next"))
    }

    @Test fun `scans past a long list line that is not a heading`() {
        val body = "- " + "step ".repeat(100) + "\n---\n\n"
        val title = thinkingTitle(body + "## Next", false)
        assertEquals("next", title.heading)
        assertEquals(body, title.body)
    }

    @Test fun `headings inside fenced code blocks are ignored`() {
        val text = listOf("```md", "# Not the title", "```", "## Reviewing logs", "Done").joinToString("\n")
        val title = thinkingTitle(text, false)
        assertEquals("reviewing logs", title.heading)
        assertEquals(listOf("```md", "# Not the title", "```", "Done").joinToString("\n"), title.body)
    }

    @Test fun `common inline markdown is cleaned from headings`() {
        val title = thinkingTitle("### **Configuring** `model` settings [docs](https://example.com) ###", false)
        assertEquals("configuring model settings docs", title.heading)
        assertEquals("", title.body)
    }

    @Test fun `acronym and mixed case heading starts are preserved`() {
        assertEquals("API configuration", heading("### API configuration"))
        assertEquals("GitHub Actions", heading("### GitHub Actions"))
    }

    @Test fun `streaming repair leaves identifiers list markers and code alone`() {
        assertEquals("Check user_id", preview("Check user_id", true))
        assertEquals("- First item", preview("* First item", true))
        assertEquals("**literal", preview("```md\n**literal", true))
        assertEquals("See docs", preview("See [docs](https://exam", true))
        assertEquals("See", preview("See ![alt](https://exam", true))
    }

    @Test fun `a fence is not a blank prefix for a later paragraph`() {
        assertEquals(null, heading("```\n# ignored\n```\nChecking files\n\nMore text"))
        assertEquals("checking files", heading("\r\nChecking files\r\n \r\nMore text"))
        assertEquals("More text", body("\r\nChecking files\r\n \r\nMore text"))
    }

    @Test fun `thinking disclosure agrees with JavaScript body trimming`() {
        assertFalse(thinkingTitle("\uFEFF\u00A0", streaming = false).hasBody)
        assertTrue(thinkingTitle("\u001C", streaming = false).hasBody)
    }

    @Test fun `BOM-only line separates heading and nonbreaking space is removed from body`() {
        assertEquals(ThinkingTitle("Keep going.", heading = "prepare setup"),
            thinkingTitle("Prepare setup\n\uFEFF\n\u00A0Keep going.", streaming = true))
    }

    @Test fun `preview preserves file separators outside JavaScript whitespace`() {
        assertEquals("\u001CHello", preview("\u001CHello"))
    }

    @Test fun `streaming emphasis detection uses JavaScript whitespace and line breaks`() {
        assertEquals(ThinkingTitle("\uFEFF**Checking the co"), thinkingTitle("\uFEFF**Checking the co", true))
        assertEquals("\u001CChecking the co", preview("\u001C**Checking the co", streaming = true))
        assertEquals("Checking the co", preview("**Checking\u2028the co", streaming = true))
        assertEquals("Checking the co", preview("__Checking\u2029the co", streaming = true))
    }

    @Test fun `previews use rendered GFM table and strikethrough text`() {
        assertEquals("Inspect old data", preview("Inspect ~~old~~ data"))
        assertEquals("Name Value Key 1", preview("| Name | Value |\n| --- | --- |\n| Key | 1 |"))
    }

    @Test fun `preview does not split a joined emoji`() {
        val cluster = "\uD83D\uDC69\u200D\uD83D\uDCBB"
        val prefix = "a".repeat(99)
        assertEquals("$prefix$cluster…", preview("$prefix${cluster}z"))
    }

    @Test fun `notification markdown keeps line breaks and strips inline markup`() {
        assertEquals("Bold code docs", markdownText("**Bold** `code` [docs](https://example.com)"))
        assertEquals("- one\n- two", markdownText("- one\n- two"))
        assertEquals("First\n\nSecond", markdownText("First\n\nSecond"))
        assertEquals("", markdownText(""))
    }

}
