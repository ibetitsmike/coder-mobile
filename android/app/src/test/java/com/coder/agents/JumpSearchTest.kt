package com.coder.agents

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import java.io.IOException
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class JumpSearchTest {
    private fun chat(id: String, title: String, at: Long = 0, turn: String? = null) =
        ChatSummary(id, title, ChatStatus.Waiting, Instant.ofEpochSecond(at), lastTurn = turn)

    private fun workspace(id: String, name: String, template: String = "Docker") = Workspace(id, name, "u", "mike", "t", template,
        WorkspaceBuild("b", BuildStatus.Running, "start", "v", BuildStatus.Succeeded))

    private val chats = mutableMapOf("" to listOf(chat("1", "Fix the docker cache", 1), chat("2", "Write docs", 2, "Explained docker layers")))
    private val spaces = mutableMapOf("" to listOf(workspace("a", "api"), workspace("b", "docker-lab", "Linux")))
    private val search = JumpSearch({ chats[it] ?: throw IOException() }, { spaces[it] ?: throw IOException() })
    private fun keys() = search.results("New chat").map { it.key }

    @Test fun `an empty search shows new chat, the six latest chats and the workspaces`() = runTest {
        chats[""] = (1..8L).map { chat("$it", "Chat $it", it) }
        search.load("")
        assertEquals(listOf("new", "chat:8", "chat:7", "chat:6", "chat:5", "chat:4", "chat:3", "workspace:a", "workspace:b"), keys())
        assertFalse(search.loading)
    }

    @Test fun `names come before other matches and rows found by the server alone`() = runTest {
        search.load("")
        search.text = " Docker "
        assertTrue(search.loading)
        assertEquals(listOf("chat:1", "workspace:b", "chat:2", "workspace:a"), keys())
        chats["Docker"] = listOf(chat("9", "Said in a message"), chat("1", "Fix the docker cache", 1))
        spaces["Docker"] = listOf(workspace("c", "docker-old"))
        search.load("Docker")
        assertFalse(search.loading)
        assertEquals(listOf("chat:1", "workspace:b", "workspace:c", "chat:2", "chat:9", "workspace:a"), keys())
        // The next letter drops what only the server matched, until it answers again.
        search.text = "Docker-"
        assertEquals(listOf("workspace:b", "workspace:c"), keys())
    }

    @Test fun `one half failing keeps the other`() = runTest {
        chats["api"] = emptyList()
        search.text = "api"
        search.load("api")
        assertTrue(search.workspacesFailed)
        assertFalse(search.chatsFailed)
        search.reset()
        assertFalse(search.workspacesFailed)
        assertTrue(search.loading)
        assertEquals(listOf("new"), keys())
    }

    @Test fun `one slow half does not hold the other`() = runTest {
        val slow = CompletableDeferred<List<ChatSummary>>()
        val search = JumpSearch({ slow.await() }, { spaces.getValue("") })
        backgroundScope.launch { search.load("") }
        runCurrent()
        assertEquals(listOf("new", "workspace:a", "workspace:b"), search.results("New chat").map { it.key })
        assertTrue(search.loading)
    }

    @Test fun `new chat shows while its name is typed`() = runTest {
        search.text = "new c"
        assertEquals(listOf("new"), keys())
        search.text = "chat"
        assertEquals(emptyList<String>(), keys())
    }
}
