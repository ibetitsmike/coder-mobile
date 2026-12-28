import DesignKit
import SwiftUI
import UIKit

extension View {
    /// The presentations the workspace actions open: confirmations, the
    /// delete dialog, the build error dialog, the ephemeral parameters dialog, the logs share sheet, the terminal and the toast banner. Apply
    /// once around the Workspaces navigation stack.
    public func workspaceActionsPresentations(_ actions: WorkspaceActionsModel) -> some View {
        modifier(WorkspaceActionsPresentations(actions: actions))
    }
}

struct WorkspaceActionsPresentations: ViewModifier {
    @Bindable var actions: WorkspaceActionsModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                actions.confirmation?.title ?? "",
                isPresented: Binding(
                    get: { actions.confirmation != nil },
                    set: { if !$0 { actions.confirmation = nil } }
                ),
                titleVisibility: .visible,
                presenting: actions.confirmation
            ) { confirmation in
                Button(confirmation.confirmLabel, role: confirmation.destructive ? .destructive : nil) {
                    actions.confirm(confirmation)
                }
                Button(L10n.string("dialog.cancel"), role: .cancel) {}
            } message: { confirmation in
                if let version = confirmation.versionMessage, !version.isEmpty {
                    Text(verbatim: "\(confirmation.message)\n\n\(version)")
                } else if dynamicTypeSize.isAccessibilitySize, let short = confirmation.shortMessage {
                    Text(verbatim: short)
                } else {
                    Text(verbatim: confirmation.message)
                }
            }
            .alert(
                actions.buildError?.title ?? "",
                isPresented: Binding(
                    get: { actions.buildError != nil },
                    set: { if !$0 { actions.buildError = nil } }
                ),
                presenting: actions.buildError
            ) { prompt in
                Button(prompt.buttonLabel) { actions.parametersRequest = prompt.parameters }
                Button(L10n.string("dialog.cancel"), role: .cancel) {}
            } message: { prompt in
                Text(verbatim: prompt.lines.joined(separator: "\n"))
            }
            .sheet(item: $actions.ephemeralPrompt, onDismiss: actions.ephemeralPromptDismissed) { prompt in
                EphemeralParametersSheet(prompt: prompt, actions: actions)
            }
            .sheet(item: $actions.deletePrompt) { prompt in
                WorkspaceDeleteSheet(prompt: prompt, actions: actions)
            }
            .sheet(item: $actions.logsArchive) { archive in
                ActivitySheet(items: [archive.url])
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            }
            .fullScreenCover(item: $actions.terminal) { request in
                if let service = actions.terminalService {
                    WorkspaceTerminalView(request: request, service: service) {
                        await actions.portForwardHost(for: request)
                    } onClose: {
                        actions.terminal = nil
                    }
                }
            }
            .fullScreenCover(item: $actions.files) { request in
                FilesView(model: request.model, isSupported: request.isSupported) {
                    actions.files = nil
                    Task { await request.model.close() }
                }
            }
            .overlay(alignment: .top) {
                CoderToastOverlay(toast: $actions.toast)
            }
    }
}
