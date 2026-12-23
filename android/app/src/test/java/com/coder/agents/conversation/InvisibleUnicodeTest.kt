package com.coder.agents.conversation

import com.coder.agents.wire.countInvisibleCharacters
import org.junit.Assert.assertEquals
import org.junit.Test

class InvisibleUnicodeTest {
    @Test fun `counts every listed invisible group exactly`() {
        assertEquals(5, countInvisibleCharacters("\u00ad\u034f\u061c\u180e\ufeff"))
        assertEquals(4, countInvisibleCharacters("\u200b\u200d\u200e\u200f"))
        assertEquals(5, countInvisibleCharacters("\u202a\u202b\u202c\u202d\u202e"))
        assertEquals(5, countInvisibleCharacters("\u2060\u2061\u2062\u2063\u2064"))
        assertEquals(4, countInvisibleCharacters("\u2066\u2067\u2068\u2069"))
        assertEquals(6, countInvisibleCharacters("\u206a\u206b\u206c\u206d\u206e\u206f"))
        assertEquals(3, countInvisibleCharacters("\ufff9\ufffa\ufffb"))
    }

    @Test fun `permitted separators neighbors tabs emoji and astral text stay uncounted`() {
        assertEquals(0, countInvisibleCharacters("\u00ac\u00ae\u034e\u0350\u061b\u180d\u180f\u200a\u200c\u2010\u2029\u202f\u2065\u2070\ufff8\ufffc"))
        assertEquals(0, countInvisibleCharacters("\t\n\r "))
        assertEquals(0, countInvisibleCharacters("\ud83d\ude00"))
        assertEquals(0, countInvisibleCharacters("\ud800"))
        assertEquals(0, countInvisibleCharacters(""))
        assertEquals(0, countInvisibleCharacters("plain English text"))
    }

    @Test fun `mixed scripts with permitted ZWNJ count only the hidden characters`() {
        assertEquals(1, countInvisibleCharacters("سلام\u200cجهان\u200bworld\tok"))
        assertEquals(3, countInvisibleCharacters("a\u202eb\u2066c\ufeff"))
    }
}
