package com.coder.agents

import okhttp3.HttpUrl.Companion.toHttpUrl

/** What a `com.coder.mobile://` link opens on the current deployment. It never sends anything. */
internal sealed interface AppLink : AppEntry {
    data class Chat(val id: String) : AppLink
    data class Workspace(val id: String) : AppLink

    /** The web's `/agents` link parameters. [build] is a failed build to debug, and wins if the deployment offers that. */
    data class NewChat(val prompt: String? = null, val build: String? = null) : AppLink
    data object Agents : AppLink

    companion object {
        private const val prefix = "com.coder.mobile://"
        private val uuid = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")

        fun from(link: String?): AppLink? {
            if (link == null || !link.startsWith(prefix)) return null
            val target = link.removePrefix(prefix).substringBefore('#')
            val path = target.substringBefore('?').removeSuffix("/").split('/')
            val id = path.getOrNull(1)?.takeIf { path.size == 2 && uuid.matches(it) }
            return when (path.first()) {
                "chat" -> id?.let(::Chat)
                "workspace" -> id?.let(::Workspace)
                "new-chat" -> NewChat().takeIf { path.size == 1 }
                "agents" -> if (path.size > 1) null else {
                    // An HTTP URL decodes a query as the web does: plus is a space, and a stray percent stays.
                    val query = "http://link/".toHttpUrl().newBuilder().encodedQuery(target.substringAfter('?', "")).build()
                    val prompt = query.queryParameter("prompt")?.takeIf { it.isNotBlank() }
                    val build = query.queryParameter("debug_workspace_build")?.takeIf(uuid::matches)
                    if (prompt == null && build == null) Agents else NewChat(prompt, build)
                }
                else -> null
            }
        }
    }
}
