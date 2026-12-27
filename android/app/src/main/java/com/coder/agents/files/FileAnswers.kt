package com.coder.agents.files

import java.io.IOException
import okio.ByteString
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.toByteString

enum class FileEnd { Ok, Gone, Denied, Failed, Exists, Link, Name, Moved, Home, Mount;

    companion object {
        fun fromWord(word: String): FileEnd = when (word) {
            "ok" -> Ok
            "gone" -> Gone
            "denied" -> Denied
            "exists" -> Exists
            "link" -> Link
            "name" -> Name
            "moved" -> Moved
            "home" -> Home
            "mount" -> Mount
            else -> Failed
        }
    }
}

enum class FileKind { Folder, File, Other }

data class FileEntry(
    val name: ByteString,
    val kind: FileKind,
    val link: Boolean,
    val size: Long,
    val modified: Long,
) {
    val text: String get() = name.utf8()
}

data class FileStat(val size: Long, val modified: Long)

class FileAnswer(
    val end: FileEnd,
    val detail: String,
    private val values: Map<String, String>,
) {
    val path: ByteString? get() = values["pwd"]?.decoded()
    val data: ByteString? get() = values["data"]?.decoded()
    val count: Int? get() = values["count"]?.toIntOrNull()
    val sum: String? get() = values["sum"]

    val target: FileStat?
        get() {
            val encoded = values["target"]?.decoded() ?: return null
            return parseStats(encoded)?.singleOrNull()
        }

    val entries: List<FileEntry>?
        get() {
            val encodedNames = values["names"]?.decoded() ?: return null
            val kinds = values["kinds"] ?: return null
            val encodedStats = values["stats"]?.decoded() ?: return null
            val names = splitNames(encodedNames) ?: return null
            val stats = parseStats(encodedStats) ?: return null
            if (names.size != kinds.length || names.size != stats.size) return null

            val result = ArrayList<FileEntry>(names.size)
            for (index in names.indices) {
                val (kind, link) = when (kinds[index]) {
                    'd' -> FileKind.Folder to false
                    'f' -> FileKind.File to false
                    'o' -> FileKind.Other to false
                    'D' -> FileKind.Folder to true
                    'F' -> FileKind.File to true
                    'O' -> FileKind.Other to true
                    else -> return null
                }
                result += FileEntry(stripRelativePrefix(names[index]), kind, link, stats[index].size, stats[index].modified)
            }
            return result
        }
}

class FileFailure(val end: FileEnd, val detail: String) : IOException()

private fun String.decoded(): ByteString? = try {
    decodeBase64()
} catch (_: IllegalArgumentException) {
    null
}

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

private fun stripRelativePrefix(name: ByteString): ByteString {
    val bytes = name.toByteArray()
    if (bytes.size >= 2 && bytes[0] == '.'.code.toByte() && bytes[1] == '/'.code.toByte()) {
        return bytes.copyOfRange(2, bytes.size).toByteString()
    }
    return name
}

private fun parseStats(value: ByteString): List<FileStat>? {
    if (value.size == 0) return emptyList()
    val lines = value.utf8().split('\n').let { lines ->
        if (lines.lastOrNull()?.isEmpty() == true) lines.dropLast(1) else lines
    }
    val result = ArrayList<FileStat>(lines.size)
    for (line in lines) {
        val fields = line.trim().split(Regex("\\s+"))
        if (fields.size != 3) return null
        // The mode is validated but is not part of the app's file model.
        fields[0].toLongOrNull(16) ?: return null
        val size = fields[1].toLongOrNull() ?: return null
        val modified = fields[2].toLongOrNull() ?: return null
        result += FileStat(size, modified)
    }
    return result
}
