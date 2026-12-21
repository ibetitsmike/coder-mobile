package com.coder.agents.conversation

internal fun countInvisibleCharacters(text: String): Int = text.count {
    when (it.code) {
        0x00ad, 0x034f, 0x061c, 0x180e, 0xfeff,
        0x200b, in 0x200d..0x200f, in 0x202a..0x202e, in 0x2060..0x2064,
        in 0x2066..0x206f, in 0xfff9..0xfffb -> true
        else -> false
    }
}
