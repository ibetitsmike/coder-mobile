package com.coder.agents.ui

import com.coder.agents.chats.ChatProject
import org.junit.Assert.assertEquals
import org.junit.Test

class ProjectSearchTest {
    private val projects = listOf("Accessibility", "coder desktop", "Prototype app").map { ChatProject(it, it) }

    @Test fun `projects are found by a part of their name`() {
        assertEquals(projects, projects.named(" "))
        assertEquals(listOf("coder desktop"), projects.named(" Coder ").map { it.name })
        assertEquals(emptyList<ChatProject>(), projects.named("none"))
    }
}
