package com.coder.agents.conversation

import com.coder.agents.conversation.OverviewSection.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OverviewSectionsTest {
    private val values = mutableMapOf<String, String?>()

    private fun collapsed(chat: String) = CollapsedSections(chat, values::get, values::set).let { sections -> OverviewSection.entries.filter { it in sections } }
    private fun toggle(chat: String, section: OverviewSection) = CollapsedSections(chat, values::get, values::set).toggle(section)

    @Test fun `a stored order skips unknown and repeated ids and ends with the missing sections`() {
        assertEquals(OverviewSection.entries, OverviewSection.ordered(emptyList()))
        assertEquals(listOf(Attachments, Branches, Automations, Repositories, Subagents),
            OverviewSection.ordered(listOf("attachments", "unknown", "pull_requests", "attachments")))
    }

    @Test fun `a stored order keeps automations in its middle`() {
        assertEquals(listOf(Branches, Automations, Attachments, Repositories, Subagents),
            OverviewSection.ordered(listOf("pull_requests", "automations", "attachments")))
    }

    @Test fun `a move passes the next section that shows and keeps the hidden ones in place`() {
        val shown = listOf(Repositories, Subagents, Attachments)
        val order = OverviewSection.entries
        assertEquals(listOf(Automations, Repositories, Branches, Attachments, Subagents), order.moving(Attachments, -1, shown))
        assertEquals(listOf(Automations, Subagents, Branches, Repositories, Attachments), order.moving(Repositories, 1, shown))
        assertNull(order.moving(Repositories, -1, shown))
        assertNull(order.moving(Attachments, 1, shown))
        assertNull(order.moving(Branches, 1, shown))
    }

    @Test fun `each chat remembers its sections and branches start collapsed`() {
        assertEquals(listOf(Branches), collapsed("a"))
        toggle("a", Repositories)
        assertEquals(listOf(Repositories, Branches), collapsed("a"))
        toggle("a", Branches)
        assertEquals(listOf(Repositories), collapsed("a"))
        assertEquals(listOf(Branches), collapsed("b"))
        toggle("a", Repositories)
        assertEquals(emptyList<OverviewSection>(), collapsed("a"))
        toggle("a", Branches)
        assertEquals("[]", values.values.single())
    }

    @Test fun `the last hundred chats are kept and a broken value starts over`() {
        repeat(101) { toggle("$it", Repositories) }
        assertEquals(listOf(Branches), collapsed("0"))
        assertEquals(listOf(Repositories, Branches), collapsed("1"))
        values[values.keys.single()] = "{"
        assertEquals(listOf(Branches), collapsed("1"))
    }
}
