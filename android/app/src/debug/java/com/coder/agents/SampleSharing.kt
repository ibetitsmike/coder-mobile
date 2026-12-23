package com.coder.agents

import com.coder.agents.demo.rows
import org.json.JSONArray
import org.json.JSONObject

// A workspace ACL and the organization's members and groups, kept in memory.
internal class SampleSharing {
    private val people = listOf(person("u", "priya", "Priya Sharma"), person("u2", "sam", "Sam Ortiz"), person("sample", "demo", "Demo User"))
    private val groups = listOf(group("org", "Everyone", "", 42), group("g", "release", "Release managers", 4), group("g2", "platform", "Platform team", 7))
    private val acl = JSONObject().put("group", JSONArray()).put("users", JSONArray()).also {
        change(it, JSONObject("""{"group_roles":{"g":"use"},"user_roles":{"u":"admin"}}"""))
    }

    fun respond(resource: String, body: JSONObject?): String? = when (resource) {
        "workspace-sharing" -> """{"sharing_disabled":false}"""
        "acl" -> if (body == null) acl.toString() else "".also { change(acl, body) }
        "paginated-members" -> JSONObject().put("members", JSONArray(people)).toString()
        "groups" -> JSONArray(groups).toString()
        else -> null
    }

    private fun change(acl: JSONObject, body: JSONObject) {
        fun apply(key: String, roles: JSONObject?, directory: List<JSONObject>) {
            for (id in roles?.keys() ?: return) {
                val rows = acl.getJSONArray(key).rows()
                val role = roles.getString(id)
                val entry = JSONObject(directory.first { it.getString("id") == id }.toString()).put("role", role)
                acl.put(key, JSONArray(when {
                    role.isEmpty() -> rows.filter { it.getString("id") != id }
                    rows.any { it.getString("id") == id } -> rows.map { if (it.getString("id") == id) entry else it }
                    else -> rows + entry
                }))
            }
        }
        apply("users", body.optJSONObject("user_roles"), people)
        apply("group", body.optJSONObject("group_roles"), groups)
    }

    private fun person(id: String, username: String, name: String) = JSONObject().put("id", id).put("user_id", id)
        .put("username", username).put("name", name).put("email", "$username@example.com")

    private fun group(id: String, name: String, title: String, members: Int) = JSONObject().put("id", id).put("name", name)
        .put("display_name", title).put("total_member_count", members).put("organization_id", "org")
}
