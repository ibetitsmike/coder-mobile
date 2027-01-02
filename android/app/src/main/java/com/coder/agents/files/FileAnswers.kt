package com.coder.agents.files

import java.io.IOException
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.encodeUtf8
import okio.ByteString.Companion.toByteString

internal sealed interface UploadQuestion {
    data object UnusualName : UploadQuestion
}

internal enum class FileEnd : UploadQuestion { Ok, Gone, Denied, Failed, Exists, Link, Name, Moved, Home, Mount;

    companion object {
        fun fromWord(word: String): FileEnd =
            FileEnd.entries.firstOrNull { it.name.lowercase() == word } ?: Failed
    }
}

internal enum class FileKind { Folder, File, Other }

internal data class FileEntry(
    val name: ByteString,
    val kind: FileKind,
    val link: Boolean,
    val size: Long,
    val modified: Long,
) {
    val text: String get() = name.utf8()
}

internal data class FileStat(val size: Long, val modified: Long)

internal class FileAnswer(
    val end: FileEnd,
    val detail: String,
    private val values: Map<String, String>,
) {
    val path: ByteString? get() = values["pwd"]?.decodeBase64()
    val data: ByteString? get() = values["data"]?.decodeBase64()
    val count: Int? get() = values["count"]?.toIntOrNull()
    val sum: String? get() = values["sum"]

    val target: FileStat?
        get() {
            val encoded = values["target"]?.decodeBase64() ?: return null
            return parseStats(encoded)?.singleOrNull()
        }

    val entries: List<FileEntry>? by lazy {
        val encodedNames = values["names"]?.decodeBase64() ?: return@lazy null
        val kinds = values["kinds"] ?: return@lazy null
        val encodedStats = values["stats"]?.decodeBase64() ?: return@lazy null
        val names = splitNames(encodedNames) ?: return@lazy null
        val stats = parseStats(encodedStats) ?: return@lazy null
        if (names.size != kinds.length || names.size != stats.size) return@lazy null

        val result = ArrayList<FileEntry>(names.size)
        for (index in names.indices) {
            val (kind, link) = when (kinds[index]) {
                'd' -> FileKind.Folder to false
                'f' -> FileKind.File to false
                'o' -> FileKind.Other to false
                'D' -> FileKind.Folder to true
                'F' -> FileKind.File to true
                'O' -> FileKind.Other to true
                else -> return@lazy null
            }
            result += FileEntry(stripRelativePrefix(names[index]), kind, link, stats[index].size, stats[index].modified)
        }
        return@lazy result
    }
}

internal class FileFailure(val end: FileEnd, val detail: String) : IOException()

private fun splitNames(value: ByteString): List<ByteString>? {
    if (value.size == 0) return emptyList()
    val bytes = value.toByteArray()
    val names = mutableListOf<ByteString>()
    var start = 0
    for (index in bytes.indices) {
        if (bytes[index] == 0.toByte()) {
            names += bytes.copyOfRange(start, index).toByteString()
            start = index + 1
        }
    }
    // Every name is zero terminated. A partial final name is a damaged part.
    if (start != bytes.size) return null
    return names
}

private fun stripRelativePrefix(name: ByteString): ByteString =
    if (name.startsWith("./".encodeUtf8())) name.substring(2) else name

private fun parseStats(value: ByteString): List<FileStat>? {
    if (value.size == 0) return emptyList()
    val lines = value.utf8().split('\n').let { lines ->
        if (lines.lastOrNull()?.isEmpty() == true) lines.dropLast(1) else lines
    }
    val result = ArrayList<FileStat>(lines.size)
    for (line in lines) {
        val fields = line.trim().split(Regex("\\s+"))
        if (fields.size != 3) return null
        if (fields[0].toLongOrNull(16) == null) return null
        val size = fields[1].toLongOrNull() ?: return null
        val modified = fields[2].toLongOrNull() ?: return null
        result += FileStat(size, modified)
    }
    return result
}
