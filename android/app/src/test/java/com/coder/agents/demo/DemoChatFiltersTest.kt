package com.coder.agents.demo

import com.coder.agents.chats.ChatFilters
import com.coder.agents.chats.ChatQuery
import com.coder.agents.chats.ChatSourceOption
import com.coder.agents.chats.ChatStatusOption
import com.coder.agents.chats.DeploymentChats
import com.coder.agents.chats.PrStatus
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Test

// The demo server answers the same q terms the web emits
// (coderd/searchquery/search_test.go TestSearchChatsFrontendEmitted).
class DemoChatFiltersTest {
    private suspend fun ids(query: ChatQuery): List<String> {
        val server = DemoServer { name ->
            requireNotNull(javaClass.getResourceAsStream("/demo/$name.json")).bufferedReader().use { it.readText() }
        }
        try {
            val source = DeploymentChats(server.session(), { _, _ -> })
            return withTimeout(10_000) { source.page(query, 0).rows.map { it.id.take(8) } }
        } finally {
            server.close()
        }
    }

    @Test fun `the default filters list active chats created by the demo user`() = runBlocking {
        assertEquals(
            listOf("c27b3f26", "73f98b45", "e91faeb7", "2fe69949", "63ac7357"),
            ids(ChatQuery()),
        )
    }

    @Test fun `the archived view lists only the archived chat`() = runBlocking {
        assertEquals(listOf("3065dcac"), ids(ChatQuery(ChatFilters(archived = true))))
    }

    @Test fun `pull request status filters select their chats`() = runBlocking {
        assertEquals(
            listOf("c27b3f26"),
            ids(ChatQuery(ChatFilters.default.selectPR(PrStatus.Open, true))),
        )
        assertEquals(
            listOf("e91faeb7"),
            ids(ChatQuery(ChatFilters.default.selectPR(PrStatus.Merged, true))),
        )
        // Chats without a pull request match the None checkbox.
        assertEquals(
            listOf("73f98b45", "2fe69949", "63ac7357"),
            ids(ChatQuery(ChatFilters.default.selectPR(PrStatus.None, true))),
        )
    }

    @Test fun `the unread filter lists the unread chat`() = runBlocking {
        assertEquals(listOf("73f98b45"), ids(ChatQuery(ChatFilters.default.selectUnread(true))))
    }

    @Test fun `chat status filters pass through to the demo server`() = runBlocking {
        // Selecting an already selected status is a no-op, so the term is
        // isolated by unchecking the other four.
        val onlyError = ChatFilters.default
            .selectStatus(ChatStatusOption.RequiresAction, false)
            .selectStatus(ChatStatusOption.Running, false)
            .selectStatus(ChatStatusOption.Waiting, false)
            .selectStatus(ChatStatusOption.Paused, false)
        assertEquals(
            emptyList<String>(),
            ids(ChatQuery(onlyError)),
        )
        val onlyWaiting = onlyError.selectStatus(ChatStatusOption.Error, false)
            .selectStatus(ChatStatusOption.Waiting, true)
        assertEquals(
            emptyList<String>(),
            ids(ChatQuery(onlyError)),
        )
    }

    @Test fun `shared with me lists nothing because every demo chat belongs to the user`() = runBlocking {
        assertEquals(
            emptyList<String>(),
            ids(ChatQuery(ChatFilters(sources = listOf(ChatSourceOption.SharedWithMe)))),
        )
    }
}
