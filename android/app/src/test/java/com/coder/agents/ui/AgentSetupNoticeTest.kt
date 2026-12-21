package com.coder.agents.ui

import com.coder.agents.conversation.ChatModel
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.conversation.ModelSetup
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AgentSetupNoticeTest {
    private val empty = ModelCatalog(emptyList(), null, false)
    private val loaded = empty.copy(options = listOf(ChatModel("m", "M", "p", "P", emptyList(), null)))
    private val providers = "https://coder.example.com/ai/settings/providers".toHttpUrl()
    private val models = "https://coder.example.com/ai/settings/models?org=team".toHttpUrl()
    private val admin = ModelSetup.Admin(1, providers, models)
    private val unconfigured = admin.copy(providerCount = 0)

    @Test fun `loading or failed reads defer notices and configured options clear them`() {
        assertNull(agentSetupNotice(null, unconfigured))
        assertNull(agentSetupNotice(null, ModelSetup.Member))
        assertNull(agentSetupNotice(empty, null))
        assertNull(agentSetupNotice(loaded, ModelSetup.Member))
        assertNull(agentSetupNotice(loaded, admin))
    }

    @Test fun `admin links reflect missing providers or models independently`() {
        assertEquals(AgentSetupNotice.AdminSetup(providers, models), agentSetupNotice(empty, unconfigured))
        assertEquals(AgentSetupNotice.AdminSetup(providers, null), agentSetupNotice(loaded, unconfigured))
        assertEquals(AgentSetupNotice.AdminSetup(null, models), agentSetupNotice(empty, admin))
        assertEquals(AgentSetupNotice.Unavailable, agentSetupNotice(empty, ModelSetup.Member))
    }

    @Test fun `unsupported takes precedence with a provider link only for admins`() {
        val names = listOf("GitHub Copilot", "<custom>")
        val unsupported = empty.copy(unsupportedProviders = names)
        assertEquals(AgentSetupNotice.Unsupported(names, providers), agentSetupNotice(unsupported, unconfigured))
        assertEquals(AgentSetupNotice.Unsupported(names, null), agentSetupNotice(unsupported, ModelSetup.Member))
    }
}
