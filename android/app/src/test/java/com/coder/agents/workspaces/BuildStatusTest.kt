package com.coder.agents.workspaces

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class BuildStatusTest {
    private val known = listOf(BuildStatus.Pending, BuildStatus.Starting, BuildStatus.Running, BuildStatus.Stopping,
        BuildStatus.Stopped, BuildStatus.Failed, BuildStatus.Canceling, BuildStatus.Canceled, BuildStatus.Deleting,
        BuildStatus.Deleted, BuildStatus.Succeeded)

    @Test fun `every status reads back from its own text and an unknown one keeps it`() {
        for (status in known) assertSame(status, BuildStatus.of(status.wire))
        assertEquals(BuildStatus.Unknown("future"), BuildStatus.of("future"))
        assertEquals("future", BuildStatus.of("future").wire)
    }

    @Test fun `only a stopped, failed or canceled build is halted`() {
        assertEquals(listOf(BuildStatus.Stopped, BuildStatus.Failed, BuildStatus.Canceled),
            (known + BuildStatus.Unknown("future")).filter { it.halted })
    }
}
