package com.coder.agents.conversation

import java.time.LocalDateTime

internal fun pastedAttachment(text: String, now: LocalDateTime = LocalDateTime.now()): DraftFile? {
    if (text.length < 1000 && text.count { it == '\n' } < 9) return null
    return textAttachment("pasted-text-${stamp(now)}.txt", text)
}

internal fun textAttachment(name: String, text: String): DraftFile {
    val bytes = text.toByteArray(Charsets.UTF_8)
    val info = FileInfo(name, "text/plain", bytes.size.toLong())
    return DraftFile(TextFile(info, bytes), info)
}

private class TextFile(private val info: FileInfo, private val bytes: ByteArray) : LocalFile {
    override fun describe() = info
    override fun open() = bytes.inputStream()
}

private fun stamp(now: LocalDateTime): String {
    fun pad(value: Int) = value.toString().padStart(2, '0')
    return "${now.year}-${pad(now.monthValue)}-${pad(now.dayOfMonth)}-${pad(now.hour)}-${pad(now.minute)}-${pad(now.second)}"
}
