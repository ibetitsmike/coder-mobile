package com.coder.agents.conversation

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.auth.optionalRequest
import com.coder.agents.chats.decodeProjects
import com.coder.agents.chats.projectsUrl
import com.coder.agents.wire.Organization
import com.coder.agents.wire.optional
import com.coder.agents.wire.validResourceId
import java.text.Collator
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

internal enum class SkillSource(val prefix: String) { Personal("personal"), Organization("org"), Project("project"), Workspace("workspace") }
internal enum class ChatCommand(val trigger: String) : Submission { Compact("/compact"), Clear("/clear") }
internal data class SkillScope(val organization: String, val project: String? = null)
internal data class Skill(
    val source: SkillSource,
    val name: String,
    val description: String,
    val action: Boolean = false,
    val displayName: String? = null,
) {
    val actionLabel get() = displayName ?: name
    val actionCommand get() = displayName?.let { "/$name" }
    val qualified = "/${source.prefix}/$name"
}

internal data class SkillOption(val skill: Skill, val alias: String) {
    fun rank(query: String): Int? {
        val keys = listOf(skill.name, alias.drop(1), skill.qualified.drop(1))
        return when {
            keys.any { it.startsWith(query, ignoreCase = true) } -> 0
            keys.any { it.contains(query, ignoreCase = true) } -> 1
            skill.description.contains(query, ignoreCase = true) -> 2
            else -> null
        }
    }
}

internal data class Skills(val scope: SkillScope, val stored: List<Skill>, val failed: Set<SkillSource>) {
    fun reusableFor(requested: SkillScope, ageNanos: Long) =
        scope == requested && failed.isEmpty() && ageNanos < TimeUnit.MINUTES.toNanos(1)

    fun menu(context: PinnedContext?): SkillMenu {
        val workspace = context?.resources.orEmpty().mapNotNull { row ->
            if (row.kind != "skill" || row.status != "ok" || row.skillName == null) return@mapNotNull null
            Skill(SkillSource.Workspace, row.skillName, row.description.orEmpty())
        }.distinctBy { it.name }
        return SkillMenu(stored + workspace, failed)
    }
}

internal class SkillMenu(skills: List<Skill>, val failed: Set<SkillSource>) {
    private val names = skills.groupBy { it.name }
    val options = skills.map { skill ->
        val unique = names.getValue(skill.name).all { it.source == skill.source }
        val bare = failed.isEmpty() && skill.source != SkillSource.Workspace && unique
        SkillOption(skill, if (bare) "/${skill.name}" else skill.qualified)
    }
    val projectActions = options.filter { it.skill.action }
        .sortedWith(compareBy(Collator.getInstance(Locale.US)) { it.skill.actionLabel })
    val commands = ChatCommand.entries.filter { failed.isEmpty() && it.trigger.drop(1) !in names }

    fun matches(query: String): List<SkillOption> {
        val collator = Collator.getInstance(Locale.US)
        return options.mapNotNull { option -> option.rank(query)?.let { option to it } }
            .sortedWith(compareBy<Pair<SkillOption, Int>> { it.first.skill.source }.thenBy { it.second }
                .thenBy(collator) { it.first.skill.name }).map { it.first }
    }

    fun exact(alias: String) = options.find { it.alias == alias || it.skill.qualified == alias }
}

internal val HttpUrl.personalSkills get() = resolve("/api/experimental/users/me/skills")!!

internal class SkillRequests(origin: HttpUrl, scope: SkillScope) {
    init { require(validResourceId(scope.organization)) }
    private val organization = origin.resolve("/api/experimental/organizations")!!.newBuilder()
        .addPathSegment(scope.organization).build()
    val personal = origin.personalSkills
    val skills = organization.newBuilder().addPathSegment("skills").build()
    val preferences = organization.newBuilder().addPathSegments("members/me/skill-preferences").build()
    val project = scope.project?.takeIf(::validResourceId)?.let {
        organization.newBuilder().addPathSegments("chats/projects").addPathSegment(it).addPathSegment("skills").build()
    }
}

internal fun decodeSkills(source: SkillSource, list: JSONArray, preferences: JSONObject? = null): List<Skill>? {
    val rows = List(list.length()) { list.getJSONObject(it) }.filter { it.optBoolean("enabled") }
    if (rows.isEmpty()) return emptyList()
    val excluded = if (source == SkillSource.Organization) {
        if (preferences == null) return null
        if (!preferences.getBoolean("members_can_disable_skills")) emptySet()
        else if (preferences.getBoolean("all_skills_disabled")) return emptyList()
        else preferences.optJSONArray("disabled_skill_ids")?.strings().orEmpty().toSet()
    } else emptySet()
    return rows.mapNotNull { row ->
        val name = row.optional("name")?.takeIf { it.isNotBlank() } ?: return@mapNotNull null
        if (row.optional("id") in excluded) return@mapNotNull null
        val action = source == SkillSource.Project && row.optBoolean("action")
        Skill(source, name, row.optional("description").orEmpty(), action, row.optional("display_name")?.ifEmpty { null })
    }
}

internal class SkillDirectory(private val session: Session) {
    private val mutex = Mutex()
    private var recent: Skills? = null
    private var fetched = 0L

    suspend fun invalidate() = mutex.withLock { recent = null }

    suspend fun load(scope: SkillScope, refreshProject: Boolean = false): Skills = mutex.withLock {
        val cached = recent?.takeIf { it.reusableFor(scope, System.nanoTime() - fetched) }
        if (cached != null && (!refreshProject || scope.project == null)) return cached
        val result = withContext(Dispatchers.Default) { fetch(scope, cached) }
        // A project-only refresh does not extend the lifetime of unrelated skills.
        if (cached == null) fetched = System.nanoTime()
        recent = result
        result
    }

    private suspend fun fetch(scope: SkillScope, cached: Skills?): Skills = coroutineScope {
        val origin = session.account.origin
        val urls = SkillRequests(origin, scope)
        val personal = async {
            cached?.stored?.filter { it.source == SkillSource.Personal }
                ?: optionalRequest { decodeSkills(SkillSource.Personal, JSONArray(session.get(urls.personal))) }
        }
        val organization = async {
            if (cached != null) return@async cached.stored.filter { it.source == SkillSource.Organization }
            val preferences = async { optionalRequest { JSONObject(session.get(urls.preferences)) } }
            optionalRequest { decodeSkills(SkillSource.Organization, JSONArray(session.get(urls.skills)), preferences.await()) }
        }
        val project = urls.project?.let { url ->
            val membership = async { optionalRequest { decodeProjects(session.get(projectsUrl(origin))) } }
            var denied = false
            val list = optionalRequest {
                try {
                    JSONArray(session.get(url))
                } catch (error: HttpFailure) {
                    denied = error.status == 403 || error.status == 404
                    throw error
                }
            }
            val usable = membership.await()?.any { it.id == scope.project && it.organization == scope.organization }
            when {
                denied || usable == false -> emptyList()
                usable == null || list == null -> null
                else -> optionalRequest { decodeSkills(SkillSource.Project, list) }
            }
        }
        val lists = mapOf(SkillSource.Personal to personal.await(), SkillSource.Organization to organization.await(),
            SkillSource.Project to if (scope.project == null) emptyList() else project)
        Skills(scope, lists.values.filterNotNull().flatten(), lists.filterValues { it == null }.keys)
    }
}

internal val ConversationView.skillScope get() = record?.settings?.let { settings ->
    settings.organization.takeIf(::validResourceId)?.let { SkillScope(it, settings.project) }
}

internal val ConversationView.skillMenu get() = skills?.takeIf { it.scope == skillScope }?.menu(record?.context)

internal val ConversationView.commandCandidate: ChatCommand? get() {
    val draft = composer.draft
    if (composer.editing != null || draft.skills.isNotEmpty() || draft.comments.isNotEmpty() || draft.files.any { it.result != null }) return null
    val text = draft.text.trim()
    return ChatCommand.entries.find { it.trigger == text }
}
