package com.coder.agents.ui

import org.junit.Assert.assertEquals
import org.junit.Test

class DiffTitlesTest {
    @Test fun foldersGiveWayFromTheStart() =
        assertEquals(listOf("a/b/c.kt", "…/b/c.kt", "…/c.kt", "c.kt"), diffTitles(null, "a/b/c.kt"))

    @Test fun aNameWithoutFoldersStays() = assertEquals(listOf("c.kt"), diffTitles(null, "c.kt"))

    @Test fun aRenameEndsWithTheNewName() =
        assertEquals(listOf("a/b/c.kt → d.kt", "…/b/c.kt → d.kt", "…/c.kt → d.kt", "d.kt"), diffTitles("a/b/c.kt", "d.kt"))
}
