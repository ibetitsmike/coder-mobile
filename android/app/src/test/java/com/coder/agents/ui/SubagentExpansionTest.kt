package com.coder.agents.ui

import com.coder.agents.chats.ChatStatus
import com.coder.agents.chats.ChatSummary
import java.time.Instant
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SubagentExpansionTest {
    private fun root(id: String, child: ChatSummary? = null) =
        ChatSummary(id, "Root $id", ChatStatus.Running, Instant.EPOCH, children = listOfNotNull(child))
    private fun child(id: String, parent: String) =
        ChatSummary(id, "Child $id", ChatStatus.Waiting, Instant.EPOCH, parentId = parent)

    @Test fun `toggles are independent per parent`() {
        val expansion = SubagentExpansion()
        expansion.toggle("a")
        expansion.toggle("b")
        assertTrue(expansion.isExpanded("a"))
        assertTrue(expansion.isExpanded("b"))
        expansion.toggle("a")
        assertFalse(expansion.isExpanded("a"))
        assertTrue(expansion.isExpanded("b"))
    }

    @Test fun `a late child reveals on arrival and an absent one never does`() {
        val expansion = SubagentExpansion()
        val parent = root("p", child("c", "p"))
        expansion.select("c", null)
        assertFalse(expansion.isExpanded("p"))
        expansion.select("c", listOf(parent))
        assertTrue(expansion.isExpanded("p"))
        val absent = SubagentExpansion()
        absent.select("missing", listOf(root("p")))
        assertFalse(absent.isExpanded("p"))
    }

    @Test fun `manual collapse survives identical selects and data updates`() {
        val expansion = SubagentExpansion()
        val parent = root("p", child("c", "p"))
        expansion.select("c", listOf(parent))
        expansion.toggle("p")
        expansion.select("c", listOf(parent.copy(children = listOf(child("c", "p").copy(status = ChatStatus.Running)))))
        expansion.select("c", null)
        expansion.select("c", listOf(root("q"), parent))
        assertFalse(expansion.isExpanded("p"))
    }

    @Test fun `leaving and returning reopens the parent`() {
        val expansion = SubagentExpansion()
        val parent = root("p", child("c", "p"))
        expansion.select("c", listOf(parent))
        expansion.toggle("p")
        expansion.select(null, null)
        expansion.select("c", listOf(parent))
        assertTrue(expansion.isExpanded("p"))
        expansion.toggle("p")
        expansion.select("d", listOf(parent))
        expansion.select("c", listOf(parent))
        assertTrue(expansion.isExpanded("p"))
    }

    @Test fun `a null selection keeps existing disclosures`() {
        val expansion = SubagentExpansion()
        val parent = root("p", child("c", "p"))
        expansion.select("c", listOf(parent))
        expansion.toggle("q")
        expansion.select(null, null)
        assertTrue(expansion.isExpanded("p"))
        assertTrue(expansion.isExpanded("q"))
    }

    @Test fun `an active root stays collapsed`() {
        val expansion = SubagentExpansion()
        val parent = root("p", child("c", "p"))
        expansion.select("p", listOf(parent))
        assertFalse(expansion.isExpanded("p"))
        expansion.select("p", listOf(parent))
        assertFalse(expansion.isExpanded("p"))
    }
}
