package com.coder.agents.conversation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SpokenAnswerTest {
    private val fixes = listOf("Wait for the flush", "Retry the check", "Keep both")

    @Test fun `an option is named by its number`() {
        for (words in listOf("2", "two", "Two.", "the second one", "option 2", "number two please", "2nd", "I want the second")) {
            assertEquals(words, 1, matchSpokenOption(words, fixes))
        }
        assertEquals(0, matchSpokenOption("one", fixes))
        assertNull(matchSpokenOption("four", fixes))
        assertNull(matchSpokenOption("two or three", fixes))
    }

    @Test fun `an option is named by its label or a part of it`() {
        assertEquals(1, matchSpokenOption("Retry the check", fixes))
        assertEquals(2, matchSpokenOption("let's keep both of them", fixes))
        assertEquals(0, matchSpokenOption("the flush", fixes))
        assertNull("both fixes say it", matchSpokenOption("the", fixes))
        assertNull(matchSpokenOption("something else", fixes))
        assertNull(matchSpokenOption("", fixes))
    }

    @Test fun `a label with a number wins over an option's number`() {
        val workers = listOf("4 workers", "2 workers", "1 worker")
        assertEquals(1, matchSpokenOption("two workers", workers))
        assertEquals(0, matchSpokenOption("Four workers!", workers))
        assertEquals("only a number counts the options", 1, matchSpokenOption("two", workers))
    }

    @Test fun `an unnamed option matches only its number`() {
        val options = listOf("", "Keep")
        assertEquals(0, matchSpokenOption("one", options))
        assertNull(matchSpokenOption("whatever", options))
    }

    @Test fun `a no wins over a yes`() {
        assertTrue(isSpokenYes("Yes, do it"))
        assertTrue(isSpokenYes("okay"))
        assertFalse(isSpokenYes("yesterday"))
        assertFalse(isSpokenYes("no, that is not right"))
        assertTrue(isSpokenNo("Nope"))
        assertFalse(isSpokenNo("I know"))
    }
}
