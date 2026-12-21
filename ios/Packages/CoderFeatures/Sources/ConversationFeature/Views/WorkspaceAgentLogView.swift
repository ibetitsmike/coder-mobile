import CoderModels
import DesignKit
import SwiftUI

/// `WorkspaceAgentLogSection` (`tools/WorkspaceAgentLogSection.tsx`): the
/// agent startup log under a create or start card's build log, once the
/// call's build has started the workspace.
struct WorkspaceAgentLogView: View {
    let log: ToolBuildLog
    @Environment(WorkspaceBuildLogStore.self) private var store: WorkspaceBuildLogStore?

    var body: some View {
        if let store {
            switch store.agentSection(for: log) {
            case .hidden:
                EmptyView()
            case .waiting:
                LogNotice(icon: .loading, text: L10n.string("tool.agentLog.waiting"))
            case .agent(let agent):
                AgentStartupLogs(store: store, agent: agent, isCallRunning: log.isRunning)
                    .id(agent.id)
            }
        }
    }
}

private struct AgentStartupLogs: View {
    let store: WorkspaceBuildLogStore
    let agent: WorkspaceAgent
    let isCallRunning: Bool

    var body: some View {
        let lines = store.agentLogs[agent.id] ?? []
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            if agent.logsOverflowed {
                LogOverflowAlert(text: L10n.string("tool.agentLog.overflowed"))
            }
            if lines.isEmpty {
                if isCallRunning {
                    LogNotice(icon: .loading, text: L10n.string("tool.agentLog.waiting"))
                }
            } else {
                LogScrollBox(lastID: lines.last?.id, label: L10n.string("tool.agentLog.a11y")) {
                    LogsHeaderRow(title: L10n.string("tool.agentLog.title"), detail: agent.name)
                    LogDivider()
                    LogLinesPadding()
                    ForEach(lines) { line in
                        LogLineRow(time: line.createdAt, level: line.level, output: output(line), ansi: true)
                    }
                    LogLinesPadding()
                }
            }
        }
        .task(id: agent.id) {
            await store.followAgent(agent.id)
        }
    }

    /// `AgentLogOutput`: ANSI colors, and only the text after the last
    /// carriage return so a redrawn progress line shows its final state.
    private func output(_ line: WorkspaceAgentLog) -> String {
        let scalars = line.output.unicodeScalars
        return scalars.lastIndex(of: "\r").map { String(scalars[scalars.index(after: $0)...]) } ?? line.output
    }
}
