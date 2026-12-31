package com.coder.agents.chats

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class ProjectGroupsTest {
    @Test fun `own and shared projects keep their groups with pins first`() {
        val projects = listOf(
            ChatProject("own-other", "Own other", "org", owner = "me"),
            ChatProject("shared-other", "Shared other", "org", owner = "other"),
            ChatProject("own-pinned", "Own pinned", "org", owner = "me"),
            ChatProject("shared-pinned", "Shared pinned", "org", owner = "other"),
        )
        val day = Instant.parse("2026-01-02T00:00:00Z")
        val summaries = listOf(
            ProjectSummary("own-pinned", pinned = true, pinOrder = 2),
            ProjectSummary("shared-pinned", pinned = true, pinOrder = 1),
            ProjectSummary("own-other", lastActivityAt = day),
            ProjectSummary("shared-other", lastActivityAt = day),
        )

        val groups = projectGroups(projects, summaries, "me")

        assertEquals(listOf(ProjectTab.Yours, ProjectTab.Shared), groups.map { it.first })
        assertEquals(listOf("own-pinned", "own-other"), groups[0].second.map { it.project.id })
        assertEquals(listOf("shared-pinned", "shared-other"), groups[1].second.map { it.project.id })
    }

    @Test fun `a group without rows is omitted`() {
        val projects = listOf(ChatProject("own", "Own", "org", owner = "me"))

        val groups = projectGroups(projects, null, "me")

        assertEquals(listOf(ProjectTab.Yours), groups.map { it.first })
        assertEquals(listOf("own"), groups.single().second.map { it.project.id })
    }
}
