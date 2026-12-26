package com.coder.agents.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.chats.SKILLS_MAX_PER_OWNER
import com.coder.agents.chats.skillModelInvocable
import com.coder.agents.wire.Organization
import com.coder.agents.wire.decodeOrganizations
import com.coder.agents.wire.jsonBody
import com.coder.agents.wire.validResourceId
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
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

internal data class ManagedSkill(val id: String, val name: String, val description: String, val enabled: Boolean,
    val modelInvocable: Boolean = true)

internal fun managedSkills(body: String): List<ManagedSkill> {
    val list = JSONArray(body)
    return List(list.length()) { index ->
        val item = list.getJSONObject(index)
        ManagedSkill(item.getString("id"), item.getString("name"), item.optString("description"), item.getBoolean("enabled"),
            item.optBoolean("model_invocable", true))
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

    /** Without [content] the server keeps the file as it is. */
    fun save(name: String?, content: String?, modelInvocable: Boolean): Request {
        val body = JSONObject().put("content", content).put("model_invocable", modelInvocable).jsonBody()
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

// An organization is null when its skills failed to load, and missing when it has none enabled.
internal suspend fun Session.organizationSkills(directory: SkillDirectory, organizations: List<Organization>): Map<Organization, SkillList?> =
    coroutineScope {
        organizations.map { org -> async {
            val requests = SkillRequests(account.origin, SkillScope(org.id))
            val skills = optionalRequest { managedSkills(get(requests.skills)).filter { it.enabled } }
            org to skills?.let { SkillList(this@organizationSkills, directory, requests, it) }
        } }.awaitAll()
    }.toMap().filterValues { it == null || it.skills.orEmpty().isNotEmpty() }

internal data class SkillEditor(val name: String?, val content: String, val modelInvocable: Boolean = true) {
    // A setting that the file changes moves the switch, which is what counts when saving.
    fun edited(text: String): SkillEditor {
        val set = skillModelInvocable(text)
        return copy(content = text, modelInvocable = if (set == null || set == skillModelInvocable(content)) modelInvocable else set)
    }

    // A new skill must not keep an earlier import's setting (SkillEditorImport in SkillEditor.tsx).
    fun imported(text: String) = copy(content = text, modelInvocable = skillModelInvocable(text) ?: (name == null || modelInvocable))
}

// One list of the skills page: the personal skills, or those of the organization [org] belongs to.
internal class SkillList(private val session: Session, private val directory: SkillDirectory, private val org: SkillRequests? = null,
    skills: List<ManagedSkill>? = null) {
    private val personal = PersonalSkillRequests(session.account.origin)
    val shared get() = org != null
    var skills by mutableStateOf(skills)
        private set
    var failed by mutableStateOf(false)
        private set
    // What the member excluded, for an organization that allows it.
    var preferences by mutableStateOf<SkillPreferences?>(null)
        private set
    var busy by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var editor by mutableStateOf<SkillEditor?>(null)
        private set
    var removing by mutableStateOf<String?>(null)
        private set
    val full get() = skills.orEmpty().size >= SKILLS_MAX_PER_OWNER

    // A failed load keeps the last list. A change that ended in the meantime is newer than the loaded list.
    suspend fun load() {
        failed = false
        if (org != null) {
            val previous = preferences
            val loaded = optionalRequest { SkillPreferences.decode(session.get(org.preferences)) }
            if (previous != preferences) return
            if (loaded == null) failed = true else preferences = loaded
        } else {
            val previous = skills
            val loaded = optionalRequest { managedSkills(session.get(personal.list)) }
            if (previous != skills) return
            if (loaded == null) failed = true else skills = loaded
        }
    }

    private suspend fun detail(name: String) = JSONObject(session.get((org?.skills ?: personal.list).skillDetail(name)))

    suspend fun content(name: String): String = detail(name).getString("content")

    suspend fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        failure = null
        try {
            action()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
        } finally {
            busy = false
        }
    }

    fun create() {
        failure = null
        editor = SkillEditor(null, "")
    }

    suspend fun open(name: String) = run {
        val skill = detail(name)
        editor = SkillEditor(name, skill.getString("content"), skill.optBoolean("model_invocable", true))
    }

    fun askToRemove(name: String) {
        failure = null
        removing = name
    }

    fun close() {
        if (busy) return
        failure = null
        removing = null
        editor = null
    }

    suspend fun save(skill: SkillEditor) =
        change(personal.save(skill.name, skill.content.takeIf { it != editor?.content }, skill.modelInvocable)) { load() }

    suspend fun remove() {
        val name = removing ?: return
        change(personal.delete(name)) { skills = skills?.filterNot { it.name == name } }
    }

    suspend fun enable(skill: ManagedSkill, enabled: Boolean) =
        if (org != null) change(org.useInChats(skill.id, enabled)) { preferences = SkillPreferences.decode(it) }
        else change(personal.enable(skill.name, enabled)) {
            skills = skills?.map { if (it.id == skill.id) it.copy(enabled = enabled) else it }
        }

    suspend fun useAll(enabled: Boolean) =
        change(requireNotNull(org).useInChats(null, enabled)) { preferences = SkillPreferences.decode(it) }

    private suspend fun change(request: Request, apply: suspend (String) -> Unit) = run {
        val answer = session.request(request)
        directory.invalidate()
        editor = null
        removing = null
        apply(answer)
    }
}
