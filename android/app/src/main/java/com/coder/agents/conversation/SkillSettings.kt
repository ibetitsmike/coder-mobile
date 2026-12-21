package com.coder.agents.conversation

import com.coder.agents.auth.Session
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import okhttp3.HttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject

internal fun memberOrganizations(organizations: List<Organization>, user: JSONObject): List<Organization> {
    val ids = user.getJSONArray("organization_ids").strings().toSet()
    return organizations.filter { it.id in ids }.sortedByDescending { it.default }
}

internal suspend fun Session.memberOrganizations(): List<Organization> = coroutineScope {
    val origin = account.origin
    val user = async { JSONObject(get(origin.resolve("/api/v2/users/me")!!)) }
    memberOrganizations(decodeOrganizations(get(NewChatRequests(origin).organizations)), user.await())
}

internal data class ManagedSkill(val id: String, val name: String, val description: String, val enabled: Boolean)

internal fun managedSkills(body: String): List<ManagedSkill> {
    val list = JSONArray(body)
    return List(list.length()) { index ->
        val item = list.getJSONObject(index)
        ManagedSkill(item.getString("id"), item.getString("name"), item.optString("description"), item.getBoolean("enabled"))
    }.filter { validResourceId(it.name) }
}

internal data class SkillPreferences(val editable: Boolean, val disabled: Boolean, val excluded: Set<String>) {
    companion object {
        fun decode(body: String): SkillPreferences {
            val data = JSONObject(body)
            return SkillPreferences(data.getBoolean("members_can_disable_skills"), data.optBoolean("all_skills_disabled"),
                data.optJSONArray("disabled_skill_ids")?.strings().orEmpty().toSet())
        }
    }
}

internal fun HttpUrl.skillDetail(name: String): HttpUrl {
    require(validResourceId(name))
    return newBuilder().addPathSegment(name).build()
}

internal class PersonalSkillRequests(origin: HttpUrl) {
    val list = origin.personalSkills
    fun save(name: String?, content: String): Request {
        val body = JSONObject().put("content", content).jsonBody()
        return if (name == null) Request.Builder().url(list).post(body).build()
        else Request.Builder().url(list.skillDetail(name)).patch(body).build()
    }
    fun enable(name: String, enabled: Boolean) = Request.Builder().url(list.skillDetail(name))
        .patch(JSONObject().put("enabled", enabled).jsonBody()).build()
    fun delete(name: String) = Request.Builder().url(list.skillDetail(name)).delete().build()
}

internal fun SkillRequests.useInChats(id: String?, enabled: Boolean): Request {
    val data = if (id == null) JSONObject().put("all_skills_disabled", !enabled)
        else JSONObject().put("skills", JSONObject().put(id, enabled))
    return Request.Builder().url(preferences).patch(data.jsonBody()).build()
}

internal suspend fun skillArchive(skills: List<ManagedSkill>, content: suspend (String) -> String): ByteArray {
    val bytes = java.io.ByteArrayOutputStream()
    java.util.zip.ZipOutputStream(bytes).use { zip ->
        for (skill in skills) {
            require(validResourceId(skill.name))
            zip.putNextEntry(java.util.zip.ZipEntry("${skill.name}/SKILL.md"))
            zip.write(content(skill.name).toByteArray())
            zip.closeEntry()
        }
    }
    return bytes.toByteArray()
}
