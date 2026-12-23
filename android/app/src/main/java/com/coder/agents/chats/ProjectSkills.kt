package com.coder.agents.chats

import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import java.time.Instant
import java.time.format.DateTimeParseException
import okhttp3.HttpUrl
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

internal interface ProjectSkillSource {
    // Includes disabled skills.
    suspend fun projectSkills(project: ChatProject): List<ProjectSkill>
    suspend fun projectSkill(project: ChatProject, name: String): ProjectSkillDetail
    // A null name creates a skill.
    suspend fun saveProjectSkill(project: ChatProject, name: String?, edit: ProjectSkillEdit)
    suspend fun deleteProjectSkill(project: ChatProject, name: String)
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
        Request.Builder().url(skill(name)).delete().build()
}

private fun JSONObject.instant(key: String): Instant? =
    optional(key)?.let { time -> try { Instant.parse(time) } catch (_: DateTimeParseException) { null } }
