package com.coder.agents.demo

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.workspaces.WorkspaceRequests
import com.coder.agents.workspaces.decodeWorkspacePage
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class DemoWorkspaceFiltersTest {
    private val origin = DemoServer.origin
    private val requests = WorkspaceRequests(origin)

    private fun demo(test: (Session) -> Unit) {
        val server = DemoServer { name ->
            requireNotNull(javaClass.getResourceAsStream("/demo/$name.json")).bufferedReader().use { it.readText() }
        }
        try { test(server.session()) } finally { server.close() }
    }

    private suspend fun names(session: Session, query: String) =
        decodeWorkspacePage(session.get(requests.page(query, 0))).rows.map { it.name }

    @Test fun `the list honors every filter token the sheet sends`() = demo { session ->
        runBlocking {
            // The demo deployment's five workspaces all belong to the demo user.
            assertEquals(listOf("storefront-api", "mobile-app", "docs-site", "billing-worker", "data-pipeline"),
                names(session, "owner:me"))
            assertEquals(listOf("storefront-api", "mobile-app"), names(session, "owner:me status:running"))
            // docs-site is dormant in the sample deployment.
            assertEquals(listOf("docs-site"), names(session, "owner:me dormant:true"))
            assertEquals(listOf("data-pipeline"), names(session, "owner:me status:failed"))
            // docs-site is outdated because a required update blocks its schedule.
            assertEquals(listOf("docs-site", "data-pipeline"), names(session, "owner:me outdated:true"))
            assertEquals(listOf("storefront-api"), names(session, "owner:me template:docker-go"))
            assertEquals(listOf("storefront-api", "mobile-app", "docs-site", "billing-worker", "data-pipeline"),
                names(session, "owner:me organization:demo"))
            assertEquals(listOf("mobile-app"), names(session, "owner:me mobile"))
            assertEquals(emptyList<String>(), names(session, "owner:me template:\"docker go\""))
            // Two tokens narrow together, as the web's filter box does.
            assertEquals(emptyList<String>(), names(session, "owner:me status:running dormant:true"))
        }
    }

    @Test fun `templates list route omits the deprecated template`() = demo { session ->
        runBlocking {
            val templates = JSONArray(session.get(origin.resolve("/api/v2/templates")!!))
            assertEquals(listOf("docker-node", "docker-go-v2"), List(templates.length()) { templates.getJSONObject(it).getString("name") })
        }
    }

    @Test fun `an unknown filter key fails like the server does`() = demo { session ->
        val problem = assertThrows(HttpFailure::class.java) { runBlocking { names(session, "owner:me nosuch:1") } }
        assertEquals(400, problem.status)
        assertEquals("Invalid workspace search query.", problem.apiMessage)
    }
}
