package com.coder.agents.workspaces

import com.coder.agents.files.hasFiles
import org.json.JSONArray
import org.json.JSONObject
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceAgentsTest {
    private val sample = """{
        "id":"w", "owner_id":"me", "owner_name":"demo", "name":"dev", "template_id":"template",
        "template_name":"linux", "outdated":false, "automatic_updates":"never",
        "latest_build":{"workspace_id":"w", "id":"b", "template_version_id":"v", "initiator_id":"me",
        "status":"running", "transition":"start", "job":{"status":"succeeded"},
        "template_version_name":"v4", "resources":[{"agents":[
            {"id":"agent-one", "name":"main", "status":"connected", "lifecycle_state":"ready", "operating_system":"linux",
             "parent_id":null, "health":{"healthy":true},
             "troubleshooting_url":"https://demo.coder.invalid/troubleshooting",
             "apps":[{"id":"app-one", "slug":"code", "display_name":"Code", "health":"healthy",
                      "icon":"/emojis/1f5a5.png", "subdomain":true, "subdomain_name":"code"}]},
            {"id":"agent-two", "name":"side", "status":"connected", "lifecycle_state":"starting",
             "parent_id":"agent-one"}]}]}
    }"""

    private fun workspace() = decodeWorkspace(JSONObject(sample))

    @Test fun `apps report the web visibility rule`() {
        fun app(health: String, hidden: Boolean = false) = AgentApp("a", "code", health = health, hidden = hidden)
        assertTrue(app("healthy").offered && app("disabled").offered)
        assertFalse(app("initializing").offered || app("unhealthy").offered)
        assertFalse(app("healthy", hidden = true).offered)
        assertFalse(app("hologram").offered)
    }

    @Test fun `metadata status follows collection time age and errors`() {
        fun metadata(age: Int, interval: Int = 10, timeout: Int = 5, error: String = "", collected: String? = null) =
            decodeAgentMetadata(JSONArray().put(JSONObject()
                .put("result", JSONObject().put("age", age).put("value", "41%").put("error", error)
                    .put("collected_at", collected ?: "2026-01-01T10:00:00Z"))
                .put("description", JSONObject().put("key", "cpu").put("display_name", "CPU")
                    .put("interval", interval).put("timeout", timeout)))).single()

        val fresh = metadata(age = 3)
        assertEquals("CPU", fresh.label)
        assertEquals("41%", fresh.value)
        assertFalse(fresh.loading || fresh.stale || fresh.failed)
        assertTrue(metadata(age = 21).stale)
        assertTrue(metadata(age = 21, interval = 0).let { !it.stale && !it.failed })
        assertTrue(metadata(age = 3, error = "script failed").failed)
        assertTrue(metadata(age = 0, collected = "1970-01-01T00:00:00Z").loading)
        assertTrue(metadata(age = 0, collected = "not-a-time").loading)
    }

    @Test fun `ssh command prefers the short host for a single owned agent`() {
        val agent = workspace().agents.first()
        val single = workspace().copy(agents = listOf(agent))
        assertEquals("ssh dev.coder", sshCommand(single, agent, "me", "coder.", "coder"))
        assertEquals("ssh main.dev.demo.coder", sshCommand(single, agent, "other", "coder.", "coder"))
        // A host matching the legacy prefix needs the full hostname.
        assertEquals("ssh main.dev.demo.coder", sshCommand(single, agent, "me", "dev.", "coder"))
        assertEquals("coder ssh demo/dev", sshCommand(single, agent, "me", null, null))
        assertEquals(
            "coder ssh demo/dev.main",
            sshCommand(single.copy(agents = listOf(agent, workspace().agents[1])), agent, "me", null, null))
    }

    @Test fun `commands reject workspace and owner names that are not safe names`() {
        val row = workspace()
        val agent = row.agents.first()
        val badNames = listOf(
            "has space", "semi;colon", "quote\"name", "\$(name)", "`name`", "dev\n", "a".repeat(33), "-dev",
        )
        for (name in badNames) {
            assertNull(name, sshCommand(row.copy(name = name), agent, "me", null, null))
            assertNull(name, sshCommand(row.copy(ownerName = name), agent, "me", null, null))
            assertNull(name, orphanCommand(row.copy(name = name)))
            assertNull(name, orphanCommand(row.copy(ownerName = name)))
        }
        assertEquals("coder rm demo/dev --orphan", orphanCommand(row))
    }

    @Test fun `agent names are checked only when the command contains them`() {
        val row = workspace()
        val agent = row.agents.first()
        val single = row.copy(agents = listOf(agent))
        val badNames = listOf("has space", "semi;colon", "quote\"name", "\$(name)", "`name`", "dev\n", "-dev")
        for (name in badNames) {
            val changed = agent.copy(name = name)
            assertNull(name, sshCommand(row, changed, "me", null, null))
            assertEquals("coder ssh demo/dev", sshCommand(single, changed, "me", null, null))
            assertNull(name, sshCommand(single, changed, "other", "coder.", "coder"))
        }
        assertEquals("ssh dev.coder", sshCommand(single.copy(ownerName = "bad owner"), agent, "me", null, "coder"))
    }

    @Test fun `agent names allow mixed separators but not repeated hyphens`() {
        val row = workspace()
        val agent = row.agents.first()
        for (name in listOf("my_agent-1", "_agent")) {
            assertEquals("coder ssh demo/dev.$name", sshCommand(row, agent.copy(name = name), "me", null, null))
        }
        assertNull(sshCommand(row, agent.copy(name = "a--b"), "me", null, null))
    }

    @Test fun `host suffixes and legacy agent names follow command rules`() {
        val row = workspace()
        val agent = row.agents.first()
        val single = row.copy(agents = listOf(agent))
        for (suffix in listOf("bad;suffix", "bad suffix", "bad\n", "-bad", "a".repeat(254))) {
            assertNull(suffix, sshCommand(single, agent, "me", null, suffix))
        }
        assertEquals("ssh dev.my_suffix-1", sshCommand(single, agent, "me", null, "my_suffix-1"))
        val legacy = agent.copy(name = "old_agent")
        val multiple = row.copy(agents = listOf(agent, legacy))
        assertEquals("coder ssh demo/dev.old_agent", sshCommand(multiple, legacy, "me", null, null))
        assertEquals("ssh old_agent.dev.demo.coder",
            sshCommand(single.copy(agents = listOf(legacy)), legacy, "other", "coder.", "coder"))
    }

    @Test fun `operating system is optional and windows has no files`() {
        val agents = workspace().agents
        assertEquals("linux", agents[0].operatingSystem)
        assertNull(agents[1].operatingSystem)
        assertTrue(agents[0].hasFiles)
        assertTrue(agents[1].hasFiles)
        assertFalse(agents[0].copy(operatingSystem = "windows").hasFiles)
    }

    @Test fun `sub agents and troubleshooting survive the fixture shapes`() {
        val agents = workspace().agents
        assertEquals("agent-one", agents[0].id)
        assertEquals("agent-one", agents[1].parentId)
        assertEquals("https://demo.coder.invalid/troubleshooting", agents[0].troubleshooting)
        assertTrue(agents[0].health.healthy && agents[0].health.reason == null)
    }

    @Test fun `app links keep the path form with a trailing slash and percent encoded slugs`() {
        val origin = "https://coder.example.com/".toHttpUrl()
        val agent = workspace().agents.first()
        val app = agent.apps.single().copy(subdomain = false, subdomainName = null)
        assertEquals("https://coder.example.com/@demo/dev.main/apps/code/",
            agentAppUrl(app, workspace(), agent, origin, null).toString())
        val spaced = app.copy(slug = "50 off")
        assertEquals("https://coder.example.com/@demo/dev.main/apps/50%20off/",
            agentAppUrl(spaced, workspace(), agent, origin, null).toString())
    }

    @Test fun `subdomain apps fall back to the path form without a region`() {
        val origin = "https://coder.example.com/".toHttpUrl()
        val agent = workspace().agents.first()
        val url = agentAppUrl(agent.apps.single(), workspace(), agent, origin, null)
        assertEquals("https://coder.example.com/@demo/dev.main/apps/code/", url.toString())
    }

    @Test fun `command apps and unusable external urls have no link`() {
        val origin = "https://coder.example.com/".toHttpUrl()
        val agent = workspace().agents.first()
        assertNull(agentAppUrl(AgentApp("a", "run", command = "top"), workspace(), agent, origin, null))
        assertNull(agentAppUrl(AgentApp("a", "ide", external = true, url = "vscode://coder.coder-remote/open"),
            workspace(), agent, origin, null))
        assertNull(agentAppUrl(AgentApp("a", "ide", external = true,
            url = "vscode://coder.coder-remote/open?url=https://coder.example.com&token=\$SESSION_TOKEN"),
            workspace(), agent, origin, null))
        assertEquals("https://status.example.com/",
            agentAppUrl(AgentApp("a", "status", external = true, url = "https://status.example.com/"),
                workspace(), agent, origin, null).toString())
        assertNull(agentAppUrl(AgentApp("a", "broken", external = true), workspace(), agent, origin, null))
    }

    @Test fun `subdomain apps use the region host on the deployment scheme`() {
        val origin = "https://coder.example.com/".toHttpUrl()
        val agent = workspace().agents.first()
        val app = agent.apps.single().copy(subdomain = true, subdomainName = "code--main--dev--demo")
        val region = Region("p", "primary", "Primary", null, true, "https://access.example.com", "*.apps.example.com")
        assertEquals("https://code--main--dev--demo.apps.example.com/",
            agentAppUrl(app, workspace(), agent, origin, region).toString())
        assertEquals("https://coder.example.com/@demo/dev.main/apps/code/",
            agentAppUrl(app.copy(subdomainName = null), workspace(), agent, origin, region).toString())
        val proxy = region.copy(name = "sydney", pathAppUrl = "https://sydney.example.com", wildcard = null)
        assertEquals("https://sydney.example.com/@demo/dev.main/apps/code/",
            agentAppUrl(app, workspace(), agent, origin, proxy).toString())
        assertEquals("https://coder.example.com/@demo/dev.main/apps/code/",
            agentAppUrl(app, workspace(), agent, origin, proxy.copy(pathAppUrl = "broken")).toString())
    }

    @Test fun `only current percentages and ratios fill a meter`() {
        fun meter(value: String, stale: Boolean = false) = AgentMetadata("k", "CPU", value, stale = stale).meter
        assertEquals(0.345f, meter("34.5 %")!!, 0.001f)
        assertEquals(0.25f, meter("4/16GiB")!!, 0.001f)
        assertEquals(1f, meter("130%")!!, 0f)
        assertNull(meter("4 / 0 GB"))
        assertNull(meter("up 3 days"))
        assertNull(meter("50%", stale = true))
    }
}
