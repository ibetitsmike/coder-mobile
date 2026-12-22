package com.coder.agents.chats

import com.coder.agents.conversation.jsonBody
import com.coder.agents.conversation.validResourceId
import java.time.Instant
import okhttp3.HttpUrl
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

// One row of GET /api/experimental/organizations/{org}/chats/projects/{id}/skills
// (SkillMetadata). created_at is not shown anywhere, so it is not decoded.
internal data class ProjectSkill(
    val id: String,
    val name: String,
    val description: String,
    val enabled: Boolean,
    val action: Boolean,
    val displayName: String,
    val modelInvocable: Boolean,
    val updatedAt: Instant? = null,
)

internal fun decodeProjectSkills(body: String): List<ProjectSkill> {
    val rows = JSONArray(body)
    return List(rows.length()) { decodeProjectSkill(rows.getJSONObject(it)) }
}

internal fun decodeProjectSkill(row: JSONObject): ProjectSkill = ProjectSkill(
    id = row.optional("id").orEmpty(),
    name = row.optional("name").orEmpty(),
    description = row.optional("description").orEmpty(),
    enabled = row.optBoolean("enabled"),
    action = row.optBoolean("action"),
    displayName = row.optional("display_name").orEmpty(),
    modelInvocable = row.optBoolean("model_invocable"),
    updatedAt = row.instant("updated_at"),
)

internal fun decodeProjectSkill(body: String): ProjectSkill = decodeProjectSkill(JSONObject(body))

// A saved skill comes back with its SKILL.md content (typesGen Skill).
internal data class ProjectSkillDetail(val skill: ProjectSkill, val content: String)

internal fun decodeProjectSkillDetail(body: String): ProjectSkillDetail {
    val row = JSONObject(body)
    return ProjectSkillDetail(decodeProjectSkill(row), row.getString("content"))
}

// A create or update body (CreateSkillRequest / UpdateSkillRequest). The
// skill's name and description travel inside content's frontmatter, never as
// separate fields. Fields that stay null are omitted: a null content keeps
// the stored file, a null enabled keeps the stored switch. The display name
// is only sent while the action is on; the empty string clears the stored
// value, omission keeps it.
internal data class ProjectSkillEdit(
    val content: String? = null,
    val enabled: Boolean? = null,
    val action: Boolean? = null,
    val modelInvocable: Boolean? = null,
    val displayName: String? = null,
) {
    fun toBody(): JSONObject {
        val body = JSONObject()
        content?.let { body.put("content", it) }
        enabled?.let { body.put("enabled", it) }
        action?.let { body.put("action", it) }
        modelInvocable?.let { body.put("model_invocable", it) }
        if (action == true) body.put("display_name", displayName ?: "")
        return body
    }
}

// GET /api/experimental/organizations/{org}/chats/projects/{id}/skills,
// the same routes the web's chatProjectSkillsPath builds. The skill name in
// the detail, update and delete routes is a path segment, which OkHttp
// encodes like the web's encodeURIComponent.
internal class ProjectSkillRequests(origin: HttpUrl, organization: String, project: String) {
    init { require(validResourceId(organization) && validResourceId(project)) }
    private val base = origin.resolve("/api/experimental/organizations")!!.newBuilder()
        .addPathSegment(organization).addPathSegments("chats/projects").addPathSegment(project).addPathSegment("skills")
    val list = base.build()
    private fun skill(name: String) = list.newBuilder().addPathSegment(name).build()
    fun detail(name: String) = skill(name)
    fun create(edit: ProjectSkillEdit) = Request.Builder().url(list).post(edit.toBody().jsonBody()).build()
    fun update(name: String, edit: ProjectSkillEdit) =
        Request.Builder().url(skill(name)).patch(edit.toBody().jsonBody()).build()
    fun delete(name: String) =
        Request.Builder().url(skill(name)).delete(ByteArray(0).toRequestBody()).build()
}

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
    return if (line == "true" || line == "false" || line == "null" || line.firstOrNull()?.isDigit() == true) {
        frontmatterStringValue(line)
    } else {
        line
    }
}

internal class SkillMarkdownException(message: String) : Exception(message)

// parseSkillMarkdown projects a SKILL.md file into editor fields. It only
// lifts what the form needs; the API re-validates on save.
internal fun parseSkillMarkdown(content: String): ParsedSkillMarkdown {
    val normalized = content.replace("\uFEFF", "")
    val lines = normalized.split("\n")
    if (lines.firstOrNull()?.trim() != "---") throw SkillMarkdownException("Missing opening frontmatter delimiter.")
    val closing = (1 until lines.size).firstOrNull { lines[it].trim() == "---" } ?: -1
    if (closing < 0) throw SkillMarkdownException("Missing closing frontmatter delimiter.")
    val attributes = mutableMapOf<String, String>()
    for (index in 1 until closing) {
        val line = lines[index]
        if (line.isBlank()) continue
        val separator = line.indexOf(':')
        if (separator <= 0) throw SkillMarkdownException("Invalid frontmatter.")
        val key = line.substring(0, separator).trim()
        val value = line.substring(separator + 1).trim()
        if (value.startsWith("\"")) {
            attributes[key] = unquote(value)
        } else {
            attributes[key] = value
        }
    }
    val name = (attributes["name"] ?: throw SkillMarkdownException("Skill name is required.")).trim()
    if (name.isEmpty()) throw SkillMarkdownException("Skill name is required.")
    val body = lines.drop(closing + 1).joinToString("\n").trim()
    if (body.isEmpty()) throw SkillMarkdownException("Skill body is required.")
    val description = attributes["description"].orEmpty()
    return ParsedSkillMarkdown(
        name = name,
        description = description,
        body = body,
        modelInvocable = if (attributes["disable-model-invocation"] == "true") false else null,
    )
}

private fun unquote(value: String): String {
    val inner = value.removePrefix("\"").removeSuffix("\"")
    return inner.replace("\\\"", "\"").replace("\\\\", "\\")
}

internal data class ParsedSkillMarkdown(
    val name: String,
    val description: String,
    val body: String,
    // null keeps the editor's current value; false comes from
    // disable-model-invocation: true.
    val modelInvocable: Boolean? = null,
)

// What the composer shows for the page's skills row and what the settings
// editor imports both key off these helpers, so they live next to the model.
internal fun JSONObject.instant(key: String): Instant? =
    (opt(key) as? String)?.let { time -> try { Instant.parse(time) } catch (_: Exception) { null } }
