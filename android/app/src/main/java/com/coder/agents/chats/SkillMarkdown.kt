package com.coder.agents.chats

import org.snakeyaml.engine.v2.api.Load
import org.snakeyaml.engine.v2.api.LoadSettings
import org.snakeyaml.engine.v2.api.lowlevel.Parse
import org.snakeyaml.engine.v2.events.MappingEndEvent
import org.snakeyaml.engine.v2.events.MappingStartEvent
import org.snakeyaml.engine.v2.events.SequenceEndEvent
import org.snakeyaml.engine.v2.events.SequenceStartEvent
import org.snakeyaml.engine.v2.exceptions.MarkedYamlEngineException
import org.snakeyaml.engine.v2.exceptions.YamlEngineException
import org.snakeyaml.engine.v2.schema.CoreSchema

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
    // From disable-model-invocation. Null keeps the editor's current value.
    val modelInvocable: Boolean? = null,
)

// parseSkillMarkdown projects a SKILL.md file into editor fields. It only
// lifts what the form needs; the API re-validates on save.
internal fun parseSkillMarkdown(content: String): ParsedSkillMarkdown {
    val (attributes, body) = splitSkillMarkdown(content)
    val name = attributes.text("name")
    val description = attributes.text("description")
    if (name.isEmpty()) throw SkillMarkdownException("Skill name is required.")
    if (body.isEmpty()) throw SkillMarkdownException("Skill body is required.")
    return ParsedSkillMarkdown(name, description, body,
        modelInvocable = attributes.modelInvocable)
}

/** The automatic use that a SKILL.md file sets, also when the file is unfinished. */
internal fun skillModelInvocable(content: String): Boolean? = try {
    splitSkillMarkdown(content).first.modelInvocable
} catch (_: SkillMarkdownException) {
    null
}

private fun splitSkillMarkdown(content: String): Pair<Map<*, *>, String> {
    val lines = content.removePrefix("\uFEFF").split("\n")
    if (lines.first().trim() != "---") throw SkillMarkdownException("Missing opening frontmatter delimiter.")
    val closing = (1 until lines.size).firstOrNull { lines[it].trim() == "---" }
        ?: throw SkillMarkdownException("Missing closing frontmatter delimiter.")
    return readFrontmatter(lines.subList(1, closing).joinToString("\n")) to lines.drop(closing + 1).joinToString("\n").trim()
}

// Like the server, only a boolean counts.
private val Map<*, *>.modelInvocable get() = (this["disable-model-invocation"] as? Boolean)?.not()

private fun Map<*, *>.text(key: String): String {
    if (key !in this) return ""
    val value = this[key] as? String ?: throw SkillMarkdownException("Skill $key must be a string.")
    return value.trimEnd('\r', '\n')
}

private const val maxFrontmatterDepth = 32

private val frontmatterSettings = LoadSettings.builder().setSchema(CoreSchema())
    .setCodePointLimit(SKILL_MAX_SIZE_BYTES).build()

private fun checkFrontmatterDepth(yaml: String) {
    var open = 0
    for (event in Parse(frontmatterSettings).parseString(yaml)) {
        when (event) {
            is SequenceStartEvent, is MappingStartEvent -> {
                open++
                if (open > maxFrontmatterDepth) {
                    throw SkillMarkdownException("Invalid frontmatter: nested too deeply")
                }
            }
            is SequenceEndEvent, is MappingEndEvent -> open--
        }
    }
}

private fun readFrontmatter(yaml: String): Map<*, *> = try {
    checkFrontmatterDepth(yaml)
    Load(frontmatterSettings).loadFromString(yaml) as? Map<*, *> ?: emptyMap<String, Any>()
} catch (e: YamlEngineException) {
    throw SkillMarkdownException("Invalid frontmatter: ${(e as? MarkedYamlEngineException)?.problem ?: e.message}")
}
