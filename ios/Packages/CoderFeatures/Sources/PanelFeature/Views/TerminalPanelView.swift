import CoderModels
import DesignKit
import SwiftUI
import TerminalKit

/// The "Terminal" segment (docs/10 screen 14): a capsule per terminal tab
/// and "New terminal tab", then the active terminal, or why there is none.
struct TerminalPanelView: View {
    let model: ChatPanelModel

    var body: some View {
        VStack(spacing: 0) {
            if model.canCreateTerminal || !model.terminals.isEmpty {
                TerminalTabsRow(model: model)
                    .padding(.bottom, 12)
                    .overlay(alignment: .bottom) { Rectangle().fill(CoderColor.border).frame(height: 1) }
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let workspace = model.workspace.workspace, model.isRunning, model.agent != nil {
            if let item = model.activeTerminal, let host = model.host(for: item) {
                TerminalScreen(host: host, lifecycle: model.agent?.lifecycleState) { model.restartTerminal(item.id) }
                    .id(item.id)
            } else {
                PanelEmptyState(systemImage: "apple.terminal", title: L10n.string("terminal.state.empty"), message: nil) {
                    Button(L10n.string("panel.newTerminal"), action: model.newTerminal)
                        .buttonStyle(.bordered)
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .id(workspace.id)
            }
        } else {
            WorkspaceStateView(watch: model.workspace, isRunning: model.isRunning)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

/// One capsule per terminal, followed by the new terminal action.
private struct TerminalTabsRow: View {
    let model: ChatPanelModel
    @Environment(\.shellLayout) private var layout

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.terminals) { item in
                    PanelTabCapsule(label: item.label, isActive: item.id == model.activeTerminal?.id) {
                        model.selectTerminal(item.id)
                    } onClose: {
                        model.closeTerminal(item.id)
                    }
                }
                Button(action: model.newTerminal) {
                    Group {
                        if layout == .regular {
                            Label(L10n.string("panel.newTerminal"), systemImage: "plus")
                                .padding(.horizontal, 12)
                        } else {
                            Image(systemName: "plus").frame(width: 36)
                        }
                    }
                    .font(.system(size: 14, weight: .medium))
                    .frame(minHeight: 36)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .overlay(Capsule().strokeBorder(CoderColor.borderSecondary, lineWidth: 1))
                    .frame(minHeight: layout == .regular ? CoderMetrics.touchTarget : 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(!model.canCreateTerminal)
                .accessibilityLabel(L10n.string("panel.newTerminalTab"))
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.string("panel.terminals"))
    }
}

/// A user tab under its segment, the active one filled; its context menu
/// and VoiceOver action close it.
struct PanelTabCapsule: View {
    let label: String
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @Environment(\.shellLayout) private var layout

    var body: some View {
        Button(action: onSelect) {
            Text(verbatim: label)
                .coderTextStyle(.code)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .frame(minHeight: 36)
                .foregroundStyle(isActive ? CoderColor.contentInvert : CoderColor.contentSecondary)
                .background(Capsule().fill(isActive ? CoderColor.surfaceInvertPrimary : CoderColor.surfaceSecondary))
                .overlay(Capsule().strokeBorder(CoderColor.borderSecondary, lineWidth: isActive ? 0 : 1))
                .frame(minHeight: layout == .regular ? CoderMetrics.touchTarget : 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .contextMenu {
            Button(role: .destructive, action: onClose) {
                Label(L10n.format("panel.closeTab", label), systemImage: "xmark")
            }
        }
        .accessibilityAction(named: Text(L10n.format("panel.closeTab", label)), onClose)
    }
}

/// Why no terminal can open: stopped (with a start action), failed,
/// deleted or in flight (`AP/components/RightPanel/DesktopWorkspaceState.tsx`).
private struct WorkspaceStateView: View {
    let watch: ChatWorkspaceWatch
    let isRunning: Bool

    var body: some View {
        if let workspace = watch.workspace {
            let build = workspace.latestBuild
            if let action = watch.startAction {
                PanelEmptyState(
                    systemImage: "stop.circle",
                    title: L10n.string(action == .update ? "terminal.state.update" : "terminal.state.stopped"),
                    message: watch.startError
                ) {
                    Button(action: watch.startWorkspace) {
                        HStack(spacing: 6) {
                            if watch.isStarting { ProgressView().controlSize(.small) }
                            Text(L10n.string(action == .update ? "terminal.update" : "terminal.start"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(watch.isStarting)
                }
            } else if [.stopped, .failed, .canceled].contains(build.status) {
                PanelEmptyState(
                    systemImage: "exclamationmark.triangle",
                    title: L10n.format("terminal.state.failed", build.transition.rawValue),
                    message: nil
                )
            } else if build.status == .deleted {
                PanelEmptyState(systemImage: "trash", title: L10n.string("terminal.state.deleted"), message: nil)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(verbatim: isRunning
                        ? L10n.string("terminal.state.noAgent")
                        : L10n.format("terminal.state.transition", build.status.rawValue))
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }
}
