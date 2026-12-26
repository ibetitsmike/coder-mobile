package com.coder.agents.git

import java.io.ByteArrayOutputStream

internal data class DiffLine(val kind: Char, val text: String, val oldNumber: Int? = null, val newNumber: Int? = null)

internal data class DiffFile(val path: String, val oldPath: String?, val status: String, val lines: List<DiffLine>,
    // A symlink or a submodule, which a patch always holds in full.
    val whole: Boolean = false) {
    val additions = lines.count { it.kind == '+' }
    val deletions = lines.count { it.kind == '-' }
    val large get() = additions + deletions > 400
}

private val fileMode = Regex("""^(index \S+|new mode) 1[26]0000$""")
private val hunkHeader = Regex("""^@@ -(\d{1,10})(?:,(\d{1,10}))? \+(\d{1,10})(?:,(\d{1,10}))? @@""")

/** The first line and the line count of a hunk header's old side, then of its new side. */
internal fun String.hunkRange(): List<Int>? {
    val groups = hunkHeader.find(this)?.groupValues ?: return null
    return groups.drop(1).map { it.ifEmpty { "1" }.toIntOrNull() ?: return null }
}

private class Hunk(private var old: Int, private var left: Int, private var new: Int, private var right: Int) {
    fun consume(line: String): DiffLine? {
        val kind = line.firstOrNull() ?: ' '
        if (kind !in " +-" || (kind != '+' && left == 0) || (kind != '-' && right == 0)) return null
        val before = if (kind != '+') { left--; old++ } else null
        val after = if (kind != '-') { right--; new++ } else null
        return DiffLine(kind, line.drop(1), before, after)
    }

    companion object {
        fun parse(header: String): Hunk? {
            val (old, left, new, right) = header.hunkRange() ?: return null
            if (old == 0 && left > 0 || new == 0 && right > 0) return null
            if (old.toLong() + left - 1 > Int.MAX_VALUE || new.toLong() + right - 1 > Int.MAX_VALUE) return null
            return Hunk(old, left, new, right)
        }
    }
}

private class Patch {
    var before: String? = null
    var after: String? = null
    var mode = "M"
    var whole = false
    val lines = mutableListOf<DiffLine>()

    fun file(): DiffFile? {
        val path = (if (mode == "D") before else after)?.takeIf { it.isNotBlank() } ?: return null
        val old = before?.takeIf { it != path && it.isNotBlank() }
        return DiffFile(path, old, if (old != null && mode == "M") "R" else mode, lines, whole)
    }
}

internal fun parseUnifiedDiff(text: String): List<DiffFile> {
    val files = linkedMapOf<String, DiffFile>()
    var patch = Patch()
    var hunk: Hunk? = null
    var hasHeader = false
    fun flush() {
        patch.file()?.let { files.putIfAbsent(it.path, it) }
        patch = Patch()
        hasHeader = false
    }
    val lines = text.lineSequence().iterator()
    for (line in lines) {
        if (line.isEmpty() && !lines.hasNext()) break
        if (line.startsWith("\\ ") && patch.lines.isNotEmpty()) {
            patch.lines.add(DiffLine('\\', line))
            continue
        }
        val source = hunk?.consume(line)
        if (source != null) {
            patch.lines.add(source)
            continue
        }
        hunk = null
        when {
            line.startsWith("diff --git ") -> {
                flush()
                val paths = line.removePrefix("diff --git ")
                val mid = paths.length / 2
                val split = when {
                    paths.startsWith('"') -> paths.indexOf("\" \"b/") + 1
                    paths.startsWith(" b/", mid) -> mid
                    else -> paths.indexOf(" b/")
                }
                if (split > 0) {
                    patch.before = gitPath(paths.take(split)).removePrefix("a/")
                    patch.after = gitPath(paths.drop(split + 1)).removePrefix("b/")
                }
            }
            line.startsWith("--- ") -> {
                if (hasHeader || patch.lines.isNotEmpty()) flush()
                hasHeader = true
                val old = gitPath(line.drop(4))
                patch.before = old.takeUnless { it == "/dev/null" }?.removePrefix("a/")
                if (patch.before == null) patch.mode = "A"
            }
            hasHeader && line.startsWith("+++ ") -> {
                val new = gitPath(line.drop(4))
                patch.after = new.takeUnless { it == "/dev/null" }?.removePrefix("b/")
                if (patch.after == null) patch.mode = "D"
            }
            line.startsWith("Binary files /dev/null and ") -> patch.mode = "A"
            line.startsWith("Binary files ") && line.endsWith(" and /dev/null differ") -> patch.mode = "D"
            line.startsWith("new file mode ") -> patch.mode = "A"
            line.startsWith("deleted file mode ") -> patch.mode = "D"
            fileMode.containsMatchIn(line) -> patch.whole = true
            line.startsWith("rename from ") -> patch.before = gitPath(line.removePrefix("rename from "))
            line.startsWith("rename to ") -> patch.after = gitPath(line.removePrefix("rename to "))
            line.startsWith("@@ ") -> {
                hunk = Hunk.parse(line)
                if (hunk != null) patch.lines.add(DiffLine('@', line))
            }
        }
    }
    flush()
    return files.values.toList()
}

internal fun parseToolPatch(patch: String): List<DiffLine> {
    val file = parseUnifiedDiff(patch).firstOrNull() ?: return emptyList()
    if (file.lines.isNotEmpty()) return file.lines.filterNot { it.kind == '\\' }
    // Keep tolerating header pairs followed by marked lines without hunk coordinates.
    val lines = patch.lineSequence().iterator()
    if (!lines.hasNext() || !lines.next().startsWith("--- ")) return emptyList()
    if (!lines.hasNext() || !lines.next().startsWith("+++ ")) return emptyList()
    val fragment = Hunk(1, Int.MAX_VALUE, 1, Int.MAX_VALUE)
    return buildList {
        for (line in lines) {
            if (line.isEmpty()) break
            add(fragment.consume(line) ?: break)
        }
    }
}

private fun gitPath(field: String): String {
    val path = field.substringBefore('\t')
    if (path.length < 2 || !path.startsWith('"') || !path.endsWith('"')) return path
    val bytes = path.substring(1, path.lastIndex).toByteArray()
    val decoded = ByteArrayOutputStream(bytes.size)
    var i = 0
    while (i < bytes.size) {
        val byte = bytes[i++].toInt()
        if (byte != '\\'.code || i == bytes.size) {
            decoded.write(byte)
            continue
        }
        val escape = bytes[i++].toInt().toChar()
        val control = "abtnvfr".indexOf(escape)
        if (escape in '0'..'3' && i + 1 < bytes.size && bytes[i].toInt() in 48..55 && bytes[i + 1].toInt() in 48..55) {
            decoded.write((escape - '0') * 64 + (bytes[i++] - 48) * 8 + (bytes[i++] - 48))
        } else decoded.write(if (control >= 0) control + 7 else escape.code)
    }
    return decoded.toString(Charsets.UTF_8.name())
}
