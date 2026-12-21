package com.coder.agents.ui

import com.coder.agents.conversation.DisplayPreferences
import org.junit.Assert.assertEquals
import org.junit.Test

class ThinkingDisclosureTest {
    private fun check(mode: String, streaming: Boolean, manual: Boolean?, expected: ThinkingDisclosure) =
        assertEquals("$mode streaming=$streaming manual=$manual", expected, thinkingDisclosure(mode, streaming, manual))

    @Test fun `streaming preview without a manual choice constrains the body`() {
        check(DisplayPreferences.Preview, streaming = true, manual = null, expected = ThinkingDisclosure.Preview)
        check(DisplayPreferences.Preview, streaming = false, manual = null, expected = ThinkingDisclosure.Collapsed)
    }

    @Test fun `manual close holds while streaming`() {
        check(DisplayPreferences.Preview, streaming = true, manual = false, expected = ThinkingDisclosure.Collapsed)
        check(DisplayPreferences.Auto, streaming = true, manual = false, expected = ThinkingDisclosure.Collapsed)
    }

    @Test fun `manually reopened preview shows the full body`() {
        check(DisplayPreferences.Preview, streaming = true, manual = true, expected = ThinkingDisclosure.Expanded)
        check(DisplayPreferences.Auto, streaming = true, manual = true, expected = ThinkingDisclosure.Expanded)
    }

    @Test fun `auto follows streaming and idle stays collapsed`() {
        check(DisplayPreferences.Auto, streaming = true, manual = null, expected = ThinkingDisclosure.Expanded)
        check(DisplayPreferences.Auto, streaming = false, manual = null, expected = ThinkingDisclosure.Collapsed)
    }

    @Test fun `a manual choice overrides the always modes`() {
        check(DisplayPreferences.Expanded, streaming = false, manual = null, expected = ThinkingDisclosure.Expanded)
        check(DisplayPreferences.Expanded, streaming = true, manual = false, expected = ThinkingDisclosure.Collapsed)
        check(DisplayPreferences.Collapsed, streaming = true, manual = null, expected = ThinkingDisclosure.Collapsed)
        check(DisplayPreferences.Collapsed, streaming = true, manual = true, expected = ThinkingDisclosure.Expanded)
    }

    @Test fun `unknown mode degrades to auto`() {
        check("newer-mode", streaming = true, manual = null, expected = ThinkingDisclosure.Expanded)
        check("newer-mode", streaming = false, manual = null, expected = ThinkingDisclosure.Collapsed)
    }
}
