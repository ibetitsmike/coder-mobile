package com.coder.agents.conversation

// The invisible characters of invisibleUnicode.ts, which mirrors the server's
// sanitize.go. ZWNJ (U+200C) is left out: Persian, Urdu and Kurdish need it.
internal fun Char.isInvisible(): Boolean = when (code) {
    0x00ad, 0x034f, 0x061c, 0x180e, 0xfeff,
    0x200b, in 0x200d..0x200f, in 0x202a..0x202e, in 0x2060..0x2064,
    in 0x2066..0x206f, in 0xfff9..0xfffb -> true
    else -> false
}

internal fun countInvisibleCharacters(text: String): Int = text.count(Char::isInvisible)
