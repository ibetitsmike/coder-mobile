package com.coder.agents.demo

import com.coder.agents.auth.HttpFailure
import com.coder.agents.chats.SkillMarkdownException
import com.coder.agents.chats.parseSkillMarkdown
import com.coder.agents.chats.sanitizePrompt
import com.coder.agents.wire.nilUuid
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject

private const val root = "/api/v2/chats"
private fun now() = Instant.now().toString()
private fun JSONObject.text() = optJSONArray("content")?.rows().orEmpty()
    .filter { it.optString("type") == "text" }.joinToString(" ") { it.optString("text") }

// All mutations, including scripted replies, use the same lock as socket registration.
internal class DemoChats(
    private val fixture: (String) -> String,
    private val scope: CoroutineScope,
    private val lock: Any,
    private val publish: (String, String) -> Unit,
) {
    private val history = JSONObject(fixture("messages"))
    private val chats = JSONArray(fixture("chats")).rows().map { row ->
        Chat(row, history.optJSONArray(row.getString("id"))?.rows().orEmpty().toMutableList())
    }.associateBy { it.id }.toMutableMap()
    private val replies = JSONArray(fixture("replies")).rows()
    private val spoken = replies.filter { reply -> reply.getJSONArray("steps").rows().none { it.optString("role") == "tool" } }
    private var nextReply = 0
    private var nextId = chats.values.flatMap { it.messages }.maxOf { it.getLong("id") } + 1
    private val userId by lazy { JSONObject(fixture("user")).getString("id") }
    private val org = JSONArray(fixture("organizations")).getJSONObject(0).getString("id")
    private val projectPins = JSONArray(fixture("project-pins")).rows()
        .associate { it.getString("project_id") to it.getInt("pin_order") }.toMutableMap()
    // The projects the demo deployment serves, mutated by the create, edit
    // and delete routes below.
    private val projectRows = JSONArray(fixture("projects")).rows().toMutableList().onEach {
        it.getJSONObject("permissions").put("share", it.getString("owner_id") == userId)
    }
    // The projects' skills, keyed by name. Two seeded samples show the
    // action badge; the routes below mutate them like the server does.
    private val projectSkills = projectRows.associate { it.getString("id") to demoSkills().toMutableMap() }.toMutableMap()
    private val instructions = JSONObject(fixture("project-instructions")).let { all ->
        all.keys().asSequence().associateWith { all.getJSONObject(it).getString("instructions") }.toMutableMap()
    }
    private val projectAcls = JSONObject(fixture("project-acls")).let { all ->
        all.keys().asSequence().associateWith { all.getJSONObject(it) }.toMutableMap()
    }

    // GET and PATCH /api/v2/chats/{chat}/acl, the sheet's source of the
    // shared flag on the chat rows.
    private val acls = JSONObject(fixture("chat-acls")).let { all ->
        chats.keys.associateWith { id ->
            val acl = all.optJSONObject(id) ?: JSONObject()
            Pair(
                (acl.optJSONArray("users") ?: JSONArray()).rows().toMutableList(),
                (acl.optJSONArray("groups") ?: JSONArray()).rows().toMutableList(),
            )
        }.toMutableMap().onEach { (id, acl) -> chats.getValue(id).row.put("shared", acl.first.isNotEmpty() || acl.second.isNotEmpty()) }
    }

    fun handle(method: String, url: HttpUrl, body: JSONObject): String? {
        val path = url.encodedPath
        if (path == "/api/experimental/chats/projects") return JSONArray(projectRows).toString()
        if (path == "/api/experimental/chats/projects/summaries") return projectSummaries()
        if (path == "/api/experimental/chats/projects/pins/order") {
            if (method != "PUT") return null
            reorderProjectPins(body.getJSONArray("project_ids"))
            return ""
        }
        val segments = url.pathSegments
        if (method in setOf("PUT", "DELETE") && segments.size == 8 && segments[2] == "organizations" &&
            segments[4] == "chats" && segments[5] == "projects" && segments[7] == "pin") {
            setProjectPin(segments[6], method == "PUT")
            return ""
        }
        if (segments.size == 6 && segments[2] == "organizations" &&
            segments[4] == "chats" && segments[5] == "projects") {
            if (method == "POST") return createProject(segments[3], body)
            return null
        }
        if (segments.size == 7 && segments[2] == "organizations" &&
            segments[4] == "chats" && segments[5] == "projects") {
            val project = projectRows.firstOrNull { it.getString("id") == segments[6] } ?: throw HttpFailure(404)
            if (method == "PATCH") return updateProject(project, body)
            if (method == "DELETE") {
                deleteProject(project)
                return ""
            }
            return null
        }
        if (segments.size == 8 && segments[2] == "organizations" && segments[4] == "chats" &&
            segments[5] == "projects" && segments[7] in setOf("instructions", "acl")) {
            val project = projectRows.firstOrNull { it.getString("id") == segments[6] } ?: throw HttpFailure(404)
            return if (segments[7] == "acl") projectAcl(project, method, body) else projectInstructions(segments[6], method, body)
        }
        if (segments.size == 8 && segments[2] == "organizations" && segments[4] == "chats" &&
            segments[5] == "projects" && segments[7] == "skills") {
            val skills = projectSkills[segments[6]] ?: throw HttpFailure(404)
            if (method == "GET") return JSONArray(skills.values).toString()
            if (method == "POST") return createProjectSkill(skills, body)
            return null
        }
        if (segments.size == 9 && segments[2] == "organizations" && segments[4] == "chats" &&
            segments[5] == "projects" && segments[7] == "skills") {
            val skills = projectSkills[segments[6]] ?: throw HttpFailure(404)
            val skill = skills[segments[8]] ?: throw HttpFailure(404)
            when (method) {
                "GET" -> return skill.toString()
                "PATCH" -> return updateProjectSkill(skill, body)
                "DELETE" -> {
                    skills.remove(skill.getString("name"))
                    return ""
                }
            }
            return null
        }
        if (path == root) return if (method == "POST") create(body) else list(url)
        if (path == "$root/by-workspace") {
            val links = JSONObject()
            for (id in url.queryParameter("workspace_ids").orEmpty().split(',')) {
                val chat = chats.values.firstOrNull { !it.archived && it.row.optString("workspace_id") == id }
                if (chat != null) links.put(id, chat.id)
            }
            return links.toString()
        }
        if (!path.startsWith("$root/")) return null
        val chat = chats[url.pathSegments[3]] ?: return null
        val route = url.pathSegments.drop(4)
        return when (route.firstOrNull()) {
            null -> if (method == "PATCH") chat.update(body) else chat.row.toString()
            "messages" -> when (method) {
                "GET" -> chat.page(url)
                "PATCH" -> chat.edit(route.last().toLong(), body)
                else -> chat.submit(body)
            }
            "interrupt" -> { chat.stop(); chat.row.toString() }
            "queue" -> chat.queueChange(method, route, body)
            "compact", "clear" -> chat.boundary(route.first() == "compact")
            "context" -> chat.row.toString()
            "title" -> JSONObject().put("title", chat.prompts().firstOrNull()?.take(128) ?: chat.row.getString("title")).toString()
            "prompts" -> JSONObject().put("prompts", JSONArray(chat.prompts().reversed().map { JSONObject().put("text", it) })).toString()
            "diff" -> (JSONObject(fixture("chat-diffs")).optJSONObject(chat.id) ?: JSONObject().put("chat_id", chat.id)).toString()
            "cost" -> JSONObject(fixture("chat-costs")).optJSONObject(chat.id)?.toString()
            "attachments" -> JSONObject().put("attachments", chat.attachments(url)).toString()
            "acl" -> when (method) {
                "GET" -> chat.acl()
                "PATCH" -> chat.changeAcl(body)
                else -> null
            }
            else -> null
        }
    }

    private fun create(body: JSONObject): String {
        val id = UUID.randomUUID().toString()
        val row = JSONObject(fixture("new-chat")).put("id", id).put("root_chat_id", id)
            .put("title", body.text().trim().take(128)).put("title_source", "fallback")
            .put("created_at", now()).put("title_updated_at", now()).put("updated_at", now())
        row.getJSONObject("diff_status").put("chat_id", id)
        val chat = Chat(row, mutableListOf())
        chats[id] = chat
        chat.update(body)
        chat.watch("created")
        if (body.getJSONArray("content").length() > 0) chat.submit(body)
        return row.toString()
    }

    private fun list(url: HttpUrl): String {
        val query = url.queryParameter("q").orEmpty()
        val project = url.queryParameter("project_id")
        val link = query.substringAfter("diff_url:\"", "").substringBefore('"')
        val term = query.substringAfter("search:\"", "").substringBefore('"')
        fun field(key: String): String? = query.substringBefore("search:").split(' ')
            .firstOrNull { it.startsWith("$key:") }?.substringAfter(':')
        val archived = field("archived")?.toBooleanStrictOrNull()
        val unread = field("has_unread") == "true"
        val prStatuses = field("pr_status")?.split(',')?.filter(String::isNotEmpty)?.toSet()
        val statuses = field("status")?.split(',')?.filter(String::isNotEmpty)?.toSet()
        val sources = field("source")?.split(',')?.filter(String::isNotEmpty)?.toSet()
        val matches = chats.values.filter { chat ->
            val row = chat.row
            val state = row.optJSONObject("diff_status")?.optString("pull_request_state").orEmpty()
            val mine = row.optString("owner_id") == userId
            (project == null || row.optString("project_id") == project) &&
                (archived == null || chat.archived == archived) &&
                (!unread || row.optBoolean("has_unread")) &&
                (link.isEmpty() || row.optJSONObject("diff_status")?.optString("url").equals(link, true)) &&
                (prStatuses == null || state in prStatuses || ("none" in prStatuses && state.isEmpty())) &&
                (statuses == null || row.getString("status") in statuses) &&
                (sources == null || (mine && "created_by_me" in sources) || (!mine && "shared_with_me" in sources)) &&
                (row.getString("title").contains(term, true) || chat.messages.any { it.text().contains(term, true) })
        }.map { it.row }.sortedByDescending { Instant.parse(it.getString("updated_at")) }
        return JSONArray(matches.drop(url.queryParameter("offset")?.toInt() ?: 0)
            .take(url.queryParameter("limit")?.toInt() ?: matches.size)).toString()
    }

    fun frames(url: HttpUrl): List<String>? {
        if (!url.encodedPath.startsWith("$root/")) return null
        val chat = chats[url.pathSegments[3]] ?: return emptyList()
        if (url.encodedPath.endsWith("/stream/git")) {
            val repos = JSONObject(fixture("git")).optJSONArray(chat.row.optString("workspace_id")) ?: JSONArray()
            return listOf(JSONObject().put("type", "changes").put("repositories", repos).toString())
        }
        chat.row.put("has_unread", false)
        val since = url.queryParameter("snapshot_version")?.toLongOrNull() ?: 0
        val events = JSONArray().put(chat.statusEvent())
        for ((version, event) in chat.changes) if (version > since) events.put(JSONObject(event))
        return listOf(events.toString())
    }

    // UpdateChatPinOrder, PinChatByID and UnpinChatByID
    // (coderd/database/queries/chats.sql:138-290): the moved pin takes the
    // clamped position, an unpinned chat appends to the end, and the other
    // pins of the same owner renumber around it. A reload returns the same
    // order the client's optimistic update predicted.
    private fun renumberPins(owner: String, id: String, requested: Int) {
        val pins = chats.values
            .filter { !it.archived && it.row.optString("owner_id") == owner && it.row.optInt("pin_order", 0) > 0 }
            .sortedWith(compareBy({ it.row.optInt("pin_order") }, { it.id }))
        val updates = mutableMapOf<String, Int>()
        val current = pins.indexOfFirst { it.id == id } + 1
        when {
            requested == 0 -> if (current > 0) {
                pins.forEachIndexed { index, chat -> updates[chat.id] = if (index + 1 > current) index else index + 1 }
                updates[id] = 0
            }
            current > 0 -> {
                val desired = requested.coerceIn(1, pins.size)
                pins.forEachIndexed { index, chat ->
                    val position = index + 1
                    updates[chat.id] = when {
                        chat.id == id -> desired
                        desired < current && position in desired until current -> position + 1
                        desired > current && position in current + 1..desired -> position - 1
                        else -> position
                    }
                }
            }
            else -> {
                pins.forEachIndexed { index, chat -> updates[chat.id] = index + 1 }
                updates[id] = pins.size + 1
            }
        }
        for ((chatId, order) in updates) chats.getValue(chatId).row.put("pin_order", order)
    }

    // UpdateChatACL: one entry per user or group, role "read" adds and ""
    // removes (ChatSharingPopover.tsx:244-309). The row's shared flag tracks
    // the entries, as Shared in the Chat record (typesGenerated.ts:2210-2213).
    private fun Chat.acl(): String {
        val (users, groups) = acls.getOrPut(id) { Pair(mutableListOf(), mutableListOf()) }
        return JSONObject().put("users", JSONArray(users)).put("groups", JSONArray(groups)).toString()
    }

    private fun Chat.changeAcl(body: JSONObject): String {
        val (people, circles) = acls.getOrPut(id) { Pair(mutableListOf(), mutableListOf()) }
        changeRoles(people, circles, body)
        row.put("shared", people.isNotEmpty() || circles.isNotEmpty())
        return ""
    }

    private fun changeRoles(people: MutableList<JSONObject>, circles: MutableList<JSONObject>, body: JSONObject) {
        val members = (JSONObject(fixture("members")).optJSONArray("members") ?: JSONArray()).rows()
        val directory = JSONArray(fixture("groups")).rows()
        fun apply(rows: MutableList<JSONObject>, roles: JSONObject, fill: (String) -> JSONObject) {
            for (key in roles.keys()) {
                val at = rows.indexOfFirst { it.getString("id") == key }
                if (roles.getString(key).isEmpty()) {
                    if (at >= 0) rows.removeAt(at)
                } else {
                    val entry = fill(key)
                    if (at >= 0) rows[at] = entry else rows.add(entry)
                }
            }
        }
        body.optJSONObject("user_roles")?.let { roles -> apply(people, roles) { key ->
            val member = members.firstOrNull { it.getString("user_id") == key }
            JSONObject().put("id", key).put("username", member?.getString("username") ?: key)
                .put("name", member?.opt("name")).put("role", roles.getString(key))
        } }
        body.optJSONObject("group_roles")?.let { roles -> apply(circles, roles) { key ->
            val group = directory.firstOrNull { it.getString("id") == key }
            JSONObject().put("id", key).put("name", group?.getString("name") ?: key)
                .put("display_name", group?.opt("display_name"))
                .put("total_member_count", group?.optInt("total_member_count") ?: 1)
                .put("organization_id", org).put("role", roles.getString(key))
        } }
    }

    // Project summaries and pin mutations. Pins are per user and the counts
    // cover only the caller's own chats (DECISIONS O8 amendment, 2026-12-09);
    // the activity marks follow loadedActivity's precedence.
    private fun projectSummaries(): String {
        val rows = JSONArray()
        for (project in projectRows) {
            val id = project.getString("id")
            val own = chats.values.filter { chat ->
                !chat.archived && chat.row.optString("owner_id") == userId && chat.row.optString("project_id") == id
            }
            val statuses = own.map { it.row.getString("status") }
            val summary = JSONObject()
                .put("project_id", id)
                .put("pinned", projectPins.containsKey(id))
                .put("pin_order", projectPins[id] ?: 0)
                .put("own_chat_count", own.size)
                .put("own_unread_count", own.count { it.row.optBoolean("has_unread") })
                .put("own_running", statuses.any { it == "running" || it == "interrupting" })
                .put("own_needs_attention", statuses.any { it == "requires_action" || it == "error" || it == "paused" })
            own.maxOfOrNull { Instant.parse(it.row.getString("updated_at")) }
                ?.let { summary.put("last_activity_at", it.toString()) }
            rows.put(summary)
        }
        return rows.toString()
    }

    // POST .../organizations/{org}/chats/projects answers with the project
    // the web's create dialog then opens.
    private fun createProject(organization: String, body: JSONObject): String {
        val row = JSONObject()
            .put("id", UUID.randomUUID().toString())
            .put("organization_id", organization)
            .put("owner_id", userId)
            .put("name", body.optString("name"))
            .put("description", body.optString("description"))
            .put("icon", body.optString("icon"))
            .put("limit_templates", false).put("templates", JSONArray())
            .put("hidden_template_count", 0)
            .put("created_at", now()).put("updated_at", now())
            .put("permissions", JSONObject().put("update", true).put("delete", true).put("share", true))
        projectRows.add(0, row)
        projectSkills[row.getString("id")] = mutableMapOf()
        return row.toString()
    }

    private fun projectInstructions(id: String, method: String, body: JSONObject): String? {
        when (method) {
            "GET" -> Unit
            "PUT" -> instructions[id] = sanitizePrompt(body.getString("instructions"))
            "DELETE" -> {
                instructions.remove(id)
                return ""
            }
            else -> return null
        }
        return JSONObject().put("project_id", id).put("instructions", instructions[id].orEmpty()).toString()
    }

    // The ACL of a project without a fixture lists only its owner.
    private fun projectAcl(project: JSONObject, method: String, body: JSONObject): String? {
        val acl = projectAcls.getOrPut(project.getString("id")) {
            val user = JSONObject(fixture("user"))
            JSONObject().put("owner", JSONObject().put("id", userId).put("username", user.getString("username"))
                .put("name", user.optString("name"))).put("users", JSONArray()).put("groups", JSONArray())
        }
        if (method == "GET") return acl.toString()
        if (method != "PATCH") return null
        val users = acl.getJSONArray("users").rows().toMutableList()
        val groups = acl.getJSONArray("groups").rows().toMutableList()
        changeRoles(users, groups, body)
        acl.put("users", JSONArray(users)).put("groups", JSONArray(groups))
        val organization = project.getString("organization_id")
        project.put("member_count", users.size + 1).put("group_count", groups.size)
            .put("shared_with_everyone", groups.any { it.getString("id") == organization })
        return ""
    }

    private fun updateProject(project: JSONObject, body: JSONObject): String =
        project.put("name", body.optString("name"))
            .put("description", body.optString("description"))
            .put("icon", body.optString("icon"))
            .put("updated_at", now()).toString()

    // Deleting a project removes it and clears project_id on its chats, whose
    // owners then see the chats back in their own lists
    // (Q/chatProjects.ts:66-85).
    private fun deleteProject(project: JSONObject) {
        val id = project.getString("id")
        projectRows.remove(project)
        projectPins.remove(id)
        for (chat in chats.values.toList()) {
            if (chat.row.optString("project_id") == id) {
                chat.row.remove("project_id")
                chat.watch("project_change")
            }
        }
    }

    private fun setProjectPin(project: String, pinned: Boolean) {
        if (pinned) {
            if (project !in projectPins) projectPins[project] = (projectPins.values.maxOrNull() ?: 0) + 1
        } else {
            projectPins.remove(project)
        }
    }

    // updateChatProjectPins: the listed pins take 1, 2, ... in that order and
    // the caller's other pins follow in their current order.
    private fun reorderProjectPins(listed: JSONArray) {
        val ids = List(listed.length()) { listed.getString(it) }
        val place = ids.withIndex().associate { (index, id) -> id to index }
        val current = projectPins.entries.sortedBy { it.value }.map { it.key }
        val orders = current
            .mapIndexed { index, id -> Triple(place[id] ?: ids.size, index, id) }
            .sortedWith(compareBy({ it.first }, { it.second }))
            .mapIndexed { index, (_, _, id) -> id to index + 1 }
        projectPins.clear()
        for ((id, order) in orders) projectPins[id] = order
    }

    private inner class Chat(val row: JSONObject, val messages: MutableList<JSONObject>) {
        val id = row.getString("id")
        val archived get() = row.optBoolean("archived")
        var turn: Job? = null
        val changes = mutableListOf<Pair<Long, String>>()
        private var version = 1L
        private val queue = mutableListOf<JSONObject>()
        private val stream = "$root/$id/stream"

        fun prompts() = messages.filter { it.getString("role") == "user" }.map { it.text() }

        fun attachments(url: HttpUrl): JSONArray {
            val before = url.queryParameter("before_id")?.toLong() ?: Long.MAX_VALUE
            return JSONArray(messages.asReversed().filter { it.getLong("id") < before }.flatMap { message ->
                message.getJSONArray("content").rows().filter { it.getString("type") == "file" }.map {
                    JSONObject().put("message_id", message.getLong("id")).put("file", it).put("role", message.getString("role")).put("created_by", message.opt("created_by")) }
            })
        }

        fun page(url: HttpUrl): String {
            val limit = url.queryParameter("limit")?.toInt() ?: 50
            val before = url.queryParameter("before_id")?.toLong() ?: Long.MAX_VALUE
            val rows = messages.asReversed().filter { it.getLong("id") < before }
            return JSONObject().put("messages", JSONArray(rows.take(limit))).put("has_more", rows.size > limit)
                .put("queued_messages", JSONArray(queue)).put("snapshot_version", version).toString()
        }

        fun watch(kind: String) = publish("$root/watch", JSONObject().put("kind", kind).put("chat", row).toString())
        fun statusEvent() = JSONObject().put("type", "status").put("chat_id", id)
            .put("status", JSONObject().put("status", row.getString("status")))

        private fun status(value: String) {
            row.put("status", value).put("updated_at", now()).remove("last_error")
            publish(stream, JSONArray().put(statusEvent()).toString())
            watch("status_change")
        }

        private fun event(type: String, key: String, value: Any) {
            val event = JSONObject().put("chat_id", id).put("type", type).put(key, value).put("snapshot_version", ++version)
            changes.add(version to event.toString())
            publish(stream, JSONArray().put(event).toString())
        }

        private fun append(message: JSONObject): JSONObject {
            message.put("chat_id", id).put("id", nextId++).put("created_at", now())
                .put("model_config_id", row.getString("last_model_config_id"))
            messages.add(message)
            event("message", "message", message)
            return message
        }

        fun update(body: JSONObject): String {
            if (body.has("pin_order")) renumberPins(row.getString("owner_id"), id, body.getInt("pin_order"))
            for (key in listOf("archived", "title", "labels", "project_id", "workspace_id", "mcp_server_ids")) {
                if (body.has(key)) row.put(key, body.get(key).takeUnless { it == nilUuid })
            }
            if (body.has("read")) row.put("has_unread", !body.getBoolean("read"))
            if (body.has("title")) {
                row.put("title_updated_at", now()).put("title_source", "user")
                watch("title_change")
            }
            if (body.has("project_id")) watch("project_change")
            return row.toString()
        }

        fun edit(messageId: Long, body: JSONObject): String {
            if (turn != null) throw HttpFailure(409)
            val index = messages.indexOfFirst { it.getLong("id") == messageId && it.getString("role") == "user" }
            if (index < 0) throw HttpFailure(404)
            messages.subList(index, messages.size).clear()
            event("history_reset", "history_reset", JSONObject().put("from_message_id", messageId))
            return submit(body)
        }

        fun queueChange(method: String, route: List<String>, body: JSONObject): String {
            val item = queue.firstOrNull { it.getLong("id").toString() == route[1] } ?: throw HttpFailure(404)
            when {
                method == "DELETE" -> queue.remove(item)
                route.last() == "promote" -> { queue.remove(item); queue.add(0, item) }
                else -> {
                    item.put("editing_since", if (body.optBoolean("editing")) now() else null)
                    body.optJSONArray("content")?.let { item.put("content", it) }
                }
            }
            event("queue_update", "queued_messages", JSONArray(queue))
            if (turn == null) next()
            return ""
        }

        fun submit(body: JSONObject): String {
            if (archived) throw HttpFailure(400)
            if (turn != null) {
                body.put("id", nextId++).put("busy_behavior", "queue").put("created_at", now()).put("chat_id", id)
                queue.add(body)
                event("queue_update", "queued_messages", JSONArray(queue))
                return JSONObject().put("queued_message", body).put("queued", true).toString()
            }
            if (body.has("model_config_id")) row.put("last_model_config_id", body.getString("model_config_id"))
            if (body.has("reasoning_effort")) row.put("last_reasoning_effort", body.getString("reasoning_effort"))
            val message = append(JSONObject().put("role", "user").put("content", body.getJSONArray("content"))
                .put("created_by", row.getString("owner_id")).put("queued_message_id", body.opt("id")))
            val pool = if (row.isNull("workspace_id")) spoken else replies
            val reply = pool[nextReply++ % pool.size]
            status("running")
            turn = scope.launch {
                for (step in reply.getJSONArray("steps").rows()) {
                    delay(650)
                    synchronized(lock) {
                        if (turn !== coroutineContext[Job]) return@launch
                        val copy = JSONObject(step.toString())
                        for (part in copy.getJSONArray("content").rows()) {
                            if (part.has("tool_call_id")) part.put("tool_call_id", "${part.getString("tool_call_id")}_${message.getLong("id")}")
                        }
                        append(copy)
                    }
                }
                synchronized(lock) {
                    if (turn !== coroutineContext[Job]) return@launch
                    row.put("last_turn_summary", reply.getString("summary"))
                    watch("summary_change")
                    next()
                }
            }
            return JSONObject().put("message", message).put("queued", false).toString()
        }

        fun stop() {
            turn?.cancel()
            next()
        }

        private fun next() {
            turn = null
            status("waiting")
            val pending = queue.firstOrNull { it.isNull("editing_since") } ?: return
            queue.remove(pending)
            event("queue_update", "queued_messages", JSONArray(queue))
            submit(pending)
        }

        fun boundary(compact: Boolean): String {
            if (turn != null || archived) throw HttpFailure(409)
            val active = messages.asReversed().takeWhile { message ->
                message.getJSONArray("content").rows().none { it.optString("tool_name") in setOf("chat_cleared", "chat_summarized") }
            }
            if (active.isEmpty() || compact && active.none { it.getString("role") == "assistant" }) {
                throw HttpFailure(409, if (compact) "Nothing to compact." else "Nothing to clear.")
            }
            val name = if (compact) "chat_summarized" else "chat_cleared"
            val call = "${name}_$nextId"
            fun part(type: String) = JSONObject().put("type", type).put("tool_name", name).put("tool_call_id", call)
            val args = JSONObject().put("source", "manual")
            val result = JSONObject(args.toString())
            if (compact) {
                val summary = if (row.isNull("last_turn_summary")) row.getString("title") else row.getString("last_turn_summary")
                val usage = active.firstNotNullOfOrNull { it.optJSONObject("usage") }
                result.put("summary", summary).put("estimated_context_tokens", maxOf(1, (summary.toByteArray().size + 3) / 4))
                    .put("context_limit_tokens", usage?.optLong("context_limit"))
            }
            append(JSONObject().put("role", "assistant").put("content", JSONArray().put(part("tool-call").put("args", args))))
            append(JSONObject().put("role", "tool").put("content", JSONArray().put(part("tool-result").put("result", result))))
            status("waiting")
            return row.toString()
        }
    }
}

// The demo's project skills: the store keeps whole rows so the GET routes
// echo what the create and update routes wrote (server SkillMetadata/Skill).
internal fun demoSkills(): Map<String, JSONObject> {
    val guides = demoSkill(
        "review-database-query",
        "How to inspect and query the review database safely.",
        body = """
            |Use when a task mentions the review database.
            |
            |1. Connect read-only before exploring.
            |2. Confirm the schema with a limited SELECT first.
        """.trimMargin(),
    )
    val release = demoSkill(
        "release-notes",
        "Drafts release notes from merged pull requests.",
        action = true,
        displayName = "Release notes",
        body = """
            |Call this when someone asks for release notes.
            |
            |Group merged pull requests by feature area and keep each note to one line.
        """.trimMargin(),
    )
    return mapOf(guides.getString("name") to guides, release.getString("name") to release)
}

private fun demoSkill(name: String, description: String, body: String,
    action: Boolean = false, displayName: String = "", modelInvocable: Boolean = true): JSONObject {
    val content = "---\nname: $name\ndescription: \"$description\"\n---\n$body\n"
    val stamp = now()
    return JSONObject()
        .put("id", UUID.randomUUID().toString())
        .put("name", name)
        .put("description", description)
        .put("enabled", true)
        .put("display_name", displayName)
        .put("action", action)
        .put("model_invocable", modelInvocable)
        .put("created_at", stamp)
        .put("updated_at", stamp)
        .put("content", content)
}

// POST .../projects/{id}/skills: the name and description travel inside the
// SKILL.md content's frontmatter, like the server parses them.
internal fun createProjectSkill(skills: MutableMap<String, JSONObject>, body: JSONObject): String {
    val parsed = try {
        parseSkillMarkdown(body.getString("content"))
    } catch (_: SkillMarkdownException) {
        throw HttpFailure(400)
    }
    if (parsed.name in skills) throw HttpFailure(409)
    val row = JSONObject()
        .put("id", UUID.randomUUID().toString())
        .put("name", parsed.name)
        .put("description", parsed.description)
        .put("enabled", true)
        .put("display_name", body.optString("display_name"))
        .put("action", body.optBoolean("action"))
        .put("model_invocable", body.optBoolean("model_invocable", true))
        .put("created_at", now())
        .put("updated_at", now())
        .put("content", body.getString("content"))
    skills[row.getString("name")] = row
    return row.toString()
}

internal fun updateProjectSkill(skill: JSONObject, body: JSONObject): String {
    val content = body.optStringOrNull("content")
    if (content != null) {
        val parsed = try {
            parseSkillMarkdown(content)
        } catch (_: SkillMarkdownException) {
            throw HttpFailure(400)
        }
        skill.put("name", parsed.name).put("description", parsed.description).put("content", content)
    }
    if (body.has("enabled")) skill.put("enabled", body.getBoolean("enabled"))
    if (body.has("action")) skill.put("action", body.getBoolean("action"))
    if (body.has("model_invocable")) skill.put("model_invocable", body.getBoolean("model_invocable"))
    if (skill.optBoolean("action")) skill.put("display_name", body.optStringOrNull("display_name") ?: skill.optString("display_name"))
    skill.put("updated_at", now())
    return skill.toString()
}

private fun JSONObject.optStringOrNull(key: String): String? = opt(key) as? String
