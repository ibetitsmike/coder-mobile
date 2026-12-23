package com.coder.agents.chats

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatFiltersTest {
    @Test fun `the default state sends the web's two sidebar terms`() {
        assertEquals(listOf("archived:false", "source:created_by_me"), ChatFilters.default.qTerms)
        assertEquals(0, ChatFilters.default.modifiedCount)
    }

    @Test fun `sheet selections send the web's terms in the web's order`() {
        // Selecting an already selected chat status is a no-op, so Error is
        // isolated by unchecking the other four (FilterPopover setChatStatus).
        val filters = ChatFilters.default
            .selectArchived(active = false)
            .selectPR(PrStatus.Merged, true)
            .selectPR(PrStatus.Draft, true)
            .selectUnread(true)
            .selectStatus(ChatStatusOption.RequiresAction, false)
            .selectStatus(ChatStatusOption.Running, false)
            .selectStatus(ChatStatusOption.Waiting, false)
            .selectStatus(ChatStatusOption.Paused, false)
            .selectSource(ChatSourceOption.SharedWithMe, true)
        assertEquals(
            listOf(
                "archived:true",
                "pr_status:draft,merged",
                "has_unread:true",
                "status:error",
                "source:created_by_me,shared_with_me",
            ),
            filters.qTerms,
        )
    }

    @Test fun `selecting every chat status sends no status term`() {
        var filters = ChatFilters.default
        for (status in ChatStatusOption.entries) filters = filters.selectStatus(status, false)
        assertEquals(ChatFilters.default.copy(unread = false), filters)
        assertFalse(filters.qTerms.any { it.startsWith("status:") })
    }

    @Test fun `unchecking the last chat status re-selects all`() {
        val one = ChatFilters.default.selectStatus(ChatStatusOption.Paused, false)
        assertEquals(ChatStatusOption.entries.dropLast(1), one.statuses)
        val none = one.selectStatus(ChatStatusOption.RequiresAction, false)
            .selectStatus(ChatStatusOption.Error, false)
            .selectStatus(ChatStatusOption.Waiting, false)
            .selectStatus(ChatStatusOption.Running, false)
        assertEquals(emptyList<ChatStatusOption>(), none.statuses)
        assertTrue(none.includesStatus(ChatStatus.Paused))
    }

    @Test fun `unchecking the last source resets to created by me`() {
        val shared = ChatFilters.default.selectSource(ChatSourceOption.SharedWithMe, true)
        assertEquals(listOf(ChatSourceOption.CreatedByMe, ChatSourceOption.SharedWithMe), shared.sources)
        val reset = shared.selectSource(ChatSourceOption.SharedWithMe, false)
            .selectSource(ChatSourceOption.CreatedByMe, false)
        assertEquals(ChatFilters.default.sources, reset.sources)
        assertEquals(0, reset.modifiedCount)
    }

    @Test fun `working covers interrupting and unknown statuses only match when unfiltered`() {
        val working = ChatFilter.Working.apply(ChatFilters.default)
        assertTrue(working.includesStatus(ChatStatus.Running))
        assertTrue(working.includesStatus(ChatStatus.Interrupting))
        assertFalse(working.includesStatus(ChatStatus.Waiting))
        assertFalse(working.includesStatus(ChatStatus.Unknown("brand_new_status")))
        assertTrue(ChatFilters.default.includesStatus(ChatStatus.Unknown("brand_new_status")))
        assertEquals(listOf("status:running,interrupting"), working.qTerms.filter { it.startsWith("status:") })
    }

    @Test fun `the modified count follows the web's five filters`() {
        var filters = ChatFilters.default.selectPR(PrStatus.Open, true)
        assertEquals(1, filters.modifiedCount)
        filters = filters.selectUnread(true).selectArchived(active = false)
        assertEquals(3, filters.modifiedCount)
        filters = filters.selectSource(ChatSourceOption.SharedWithMe, true)
            .selectSource(ChatSourceOption.CreatedByMe, false)
        assertEquals(4, filters.modifiedCount)
    }

    @Test fun `reset keeps only the group by`() {
        val filters = ChatFilters.default.copy(groupBy = ChatListGroupBy.ChatStatus)
            .selectPR(PrStatus.Open, true)
            .selectUnread(true)
            .selectArchived(active = false)
        assertEquals(ChatFilters.default.copy(groupBy = ChatListGroupBy.ChatStatus), filters.reset())
        assertEquals(0, filters.reset().modifiedCount)
    }

    @Test fun `quick presets apply onto the same filter state`() {
        val scoped = ChatFilters(archived = true, sources = listOf(ChatSourceOption.SharedWithMe))
        assertEquals(
            ChatFilters(archived = true, unread = true, sources = listOf(ChatSourceOption.SharedWithMe)),
            ChatFilter.Unread.apply(scoped),
        )
        assertEquals(
            ChatFilters(archived = true, prStatuses = listOf(PrStatus.Open), sources = listOf(ChatSourceOption.SharedWithMe)),
            ChatFilter.OpenPr.apply(scoped),
        )
        assertEquals(
            ChatFilters(archived = true, statuses = listOf(ChatStatusOption.Running), sources = listOf(ChatSourceOption.SharedWithMe)),
            ChatFilter.Working.apply(scoped),
        )
        assertEquals(scoped, ChatFilter.All.apply(scoped))
    }

    @Test fun `a preset matches only its own state and carries the search pill term`() {
        assertEquals(ChatFilter.Unread, ChatFilter.presetOf(ChatFilters.default.selectUnread(true)))
        assertNull(ChatFilter.presetOf(ChatFilters.default.selectUnread(true).selectPR(PrStatus.Open, true)))
        assertNull(ChatFilter.presetOf(ChatFilters.default.selectStatus(ChatStatusOption.Waiting, false)))
        assertEquals(ChatFilter.All, ChatFilter.presetOf(ChatFilters.default))
        for (filter in ChatFilter.entries) {
            val applied = filter.apply(ChatFilters.default.copy(sources = emptyList()))
            assertEquals(filter.term, applied.qTerms.drop(1).singleOrNull())
        }
    }

    @Test fun `the saved state survives a round trip and unknown values`() {
        val filters = ChatFilters.default.copy(groupBy = ChatListGroupBy.ChatStatus)
            .selectPR(PrStatus.Closed, true).selectPR(PrStatus.None, true)
            .selectStatus(ChatStatusOption.Waiting, false)
            .selectSource(ChatSourceOption.SharedWithMe, true)
            .selectUnread(true)
            .selectArchived(active = false)
        assertEquals(filters, ChatFilters.restore(filters.saved()))
        assertEquals(ChatFilters.default, ChatFilters.restore("nonsense"))
        assertEquals(ChatFilters.default, ChatFilters.restore(""))
        assertEquals(
            ChatFilters.default.copy(prStatuses = listOf(PrStatus.Open), groupBy = ChatListGroupBy.ChatStatus),
            ChatFilters.restore("pr=open,brand_new;group=chat_status;status=brand_new"),
        )
        // A legacy saved quick filter name restores as the default state.
        assertEquals(ChatFilters.default, ChatFilters.restore("Working"))
    }
}
