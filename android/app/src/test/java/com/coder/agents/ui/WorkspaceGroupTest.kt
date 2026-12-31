package com.coder.agents.ui

import com.coder.agents.workspaces.BuildStatus
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceBuild
import org.junit.Assert.assertEquals
import org.junit.Test

class WorkspaceGroupTest {
    private val row = Workspace("w", "dev", "me", "Me", "t", "Linux",
        WorkspaceBuild("b", BuildStatus.Running, "start", "v", BuildStatus.Succeeded))

    @Test fun `every build status maps to its workspace group`() {
        val cases = listOf(
            BuildStatus.Running to WorkspaceGroupKind.Running,
            BuildStatus.Starting to WorkspaceGroupKind.Running,
            BuildStatus.Pending to WorkspaceGroupKind.Running,
            BuildStatus.Failed to WorkspaceGroupKind.Failed,
            BuildStatus.Stopping to WorkspaceGroupKind.Stopped,
            BuildStatus.Stopped to WorkspaceGroupKind.Stopped,
            BuildStatus.Canceling to WorkspaceGroupKind.Stopped,
            BuildStatus.Canceled to WorkspaceGroupKind.Stopped,
            BuildStatus.Deleting to WorkspaceGroupKind.Stopped,
            BuildStatus.Deleted to WorkspaceGroupKind.Stopped,
            BuildStatus.Succeeded to WorkspaceGroupKind.Stopped,
            BuildStatus.Unknown("future") to WorkspaceGroupKind.Stopped,
        )

        for ((status, expected) in cases) {
            val workspace = row.copy(build = row.build.copy(status = status))
            assertEquals(expected, workspaceGroup(workspace))
        }
    }
}
