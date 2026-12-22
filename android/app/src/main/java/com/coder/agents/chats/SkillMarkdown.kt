package com.coder.agents.chats

// Limits the web's site/src/pages/AgentsPage/utils/skills.ts enforces.
internal const val SKILL_MAX_SIZE_BYTES = 64 * 1024
internal const val SKILL_MAX_NAME_BYTES = 256
internal const val SKILL_MAX_DESCRIPTION_BYTES = 4096
internal const val SKILLS_MAX_PER_OWNER = 100
internal const val SKILL_MAX_DISPLAY_NAME_CHARS = 64

// isValidSkillName: lowercase letters, numbers and single hyphens.
private val skillNamePattern = Regex("^[a-z0-9]+(?:-[a-z0-9]+)*$")

internal fun isValidSkillName(name: String) =
    skillNamePattern.matches(name) && name.toByteArray(Charsets.UTF_8).size <= SKILL_MAX_NAME_BYTES

internal fun isValidSkillDescription(description: String) =
    description.toByteArray(Charsets.UTF_8).size <= SKILL_MAX_DESCRIPTION_BYTES

internal fun skillContentBytes(content: String) = content.toByteArray(Charsets.UTF_8).size

// formatKiB (site/src/utils/fileSize.ts).
internal fun formatKiB(bytes: Int) = String.format(java.util.Locale.US, "%.1f KiB", bytes / 1024.0)

// buildSkillMarkdown (site/src/pages/AgentsPage/utils/skills.ts): the name is
// quoted when YAML would read it as a boolean, null or number, the
// description is collapsed to one line and quoted, the body is trimmed and
// followed by one newline.
internal fun buildSkillMarkdown(name: String, description: String, body: String): String {
    val frontmatter = mutableListOf("---", "name: ${frontmatterNameValue(name)}")
    val line = frontmatterLineValue(description)
    if (line.isNotEmpty()) frontmatter.add("description: ${frontmatterStringValue(line)}")
    frontmatter.add("---")
    return frontmatter.joinToString("\n") + "\n" + body.trim() + "\n"
}

private fun frontmatterLineValue(value: String) = value.replace("\r\n", "\n").replace('\r', '\n').replace("\n", " ").trim()

private fun frontmatterStringValue(value: String) =
    "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

private fun frontmatterNameValue(value: String): String {
    val line = frontmatterLineValue(value)
    val quoted = line in setOf("true", "false", "null") || line.firstOrNull()?.isDigit() == true
    return if (quoted) frontmatterStringValue(line) else line
}

internal class SkillMarkdownException(message: String) : Exception(message)

internal data class ParsedSkillMarkdown(
    val name: String,
    val description: String,
    val body: String,
    // null keeps the editor's current value; false comes from
    // disable-model-invocation: true.
    val modelInvocable: Boolean? = null,
)

// parseSkillMarkdown projects a SKILL.md file into editor fields. It only
// lifts what the form needs; the API re-validates on save.
internal fun parseSkillMarkdown(content: String): ParsedSkillMarkdown {
    val lines = content.removePrefix("\uFEFF").split("\n")
    if (lines.first().trim() != "---") throw SkillMarkdownException("Missing opening frontmatter delimiter.")
    val closing = (1 until lines.size).firstOrNull { lines[it].trim() == "---" }
        ?: throw SkillMarkdownException("Missing closing frontmatter delimiter.")
    val attributes = readFrontmatter(lines.subList(1, closing).map { it.removeSuffix("\r") })
    val name = attributes.text("name")
    val description = attributes.text("description")
    val body = lines.drop(closing + 1).joinToString("\n").trim()
    if (name.isEmpty()) throw SkillMarkdownException("Skill name is required.")
    if (body.isEmpty()) throw SkillMarkdownException("Skill body is required.")
    return ParsedSkillMarkdown(name, description, body,
        modelInvocable = if (attributes["disable-model-invocation"] == true) false else null)
}

private fun Map<String, Any?>.text(key: String): String {
    if (key !in this) return ""
    val value = this[key] as? String ?: throw SkillMarkdownException("Skill $key must be a string.")
    return value.trimEnd('\r', '\n')
}

// The top-level keys of a YAML frontmatter block, read the way iOS's
// FrontmatterReader does: plain, quoted and block scalars become a String or
// a Boolean, and every other value (null, numbers, lists, maps) is null.
private fun readFrontmatter(lines: List<String>): Map<String, Any?> {
    val result = mutableMapOf<String, Any?>()
    var index = 0
    while (index < lines.size) {
        val line = lines[index++]
        if (line.isEmpty() || line[0].isWhitespace() || line[0] == '#') continue
        val separator = keySeparator.find(line)?.range?.first ?: continue
        val start = index
        while (index < lines.size && (lines[index].isEmpty() || lines[index][0] == ' ' || lines[index][0] == '\t')) index++
        val key = line.substring(0, separator).trim().removeSurrounding("\"").removeSurrounding("'")
        result[key] = frontmatterValue(line.substring(separator + 1).trim(), lines.subList(start, index))
    }
    return result
}

private val keySeparator = Regex(":(?=[ \\t]|$)")
private val yamlNumber = Regex("[-+]?(?:[0-9][0-9_]*(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][-+]?[0-9]+)?|0x[0-9a-fA-F]+|0o[0-7]+|" +
    "[-+]?\\.(?:inf|Inf|INF)|\\.(?:nan|NaN|NAN)")

private fun frontmatterValue(first: String, more: List<String>): Any? {
    val lines = (listOf(first) + more.map { it.trim() }).filter { it.isNotEmpty() }
    val joined = lines.joinToString(" ")
    return when (first.firstOrNull()) {
        null, '[', '{', '&', '*', '!' -> null
        '"' -> doubleQuoted(joined)
        '\'' -> singleQuoted.find(joined)?.groupValues?.get(1)?.replace("''", "'") ?: joined.drop(1)
        '|', '>' -> blockScalar(more, folded = first[0] == '>')
        else -> when (val plain = lines.filterNot { it.startsWith("#") }.joinToString(" ") { it.substringBefore(" #").trim() }) {
            "true", "True", "TRUE" -> true
            "false", "False", "FALSE" -> false
            "~", "null", "Null", "NULL" -> null
            else -> plain.takeUnless(yamlNumber::matches)
        }
    }
}

private val singleQuoted = Regex("^'((?:[^']|'')*)'")

private fun doubleQuoted(raw: String): String = buildString {
    var index = 1
    while (index < raw.length && raw[index] != '"') {
        if (raw[index] != '\\' || index + 1 == raw.length) {
            append(raw[index++])
            continue
        }
        val escaped = raw[index + 1]
        index += 2
        when (escaped) {
            'n' -> append('\n')
            't' -> append('\t')
            'r' -> append('\r')
            'u' -> {
                val hex = raw.drop(index).take(4)
                hex.toIntOrNull(16)?.let { append(it.toChar()) }
                index += hex.length
            }
            else -> append(escaped)
        }
    }
}

private fun blockScalar(lines: List<String>, folded: Boolean): String {
    val indent = lines.firstOrNull { it.isNotBlank() }?.indexOfFirst { !it.isWhitespace() } ?: 0
    val text = lines.joinToString("\n") { if (it.isBlank()) "" else it.drop(minOf(indent, it.indexOfFirst { c -> !c.isWhitespace() })) }
        .trim('\n')
    // Folding joins lines with a space; blank lines stay as line breaks.
    return if (folded) text.split(Regex("\n{2,}")).joinToString("\n") { it.replace('\n', ' ') } else text
}
