import CoderModels
import DesignKit
import SwiftUI
import TerminalKit

/// The full-screen terminal: the panel's terminal with a close button.
struct WorkspaceTerminalView: View {
    let request: WorkspaceTerminalRequest
    let portForward: () async -> PortForwardHost?
    let onClose: () -> Void
    @State private var host: TerminalHost

    init(
        request: WorkspaceTerminalRequest,
        service: TerminalService,
        portForward: @escaping () async -> PortForwardHost?,
        onClose: @escaping () -> Void
    ) {
        self.request = request
        self.portForward = portForward
        self.onClose = onClose
        _host = State(initialValue: TerminalHost(target: request.target, sessionID: request.sessionID, service: service))
    }

    var body: some View {
        NavigationStack {
            TerminalScreen(host: host, lifecycle: request.lifecycle) {
                host.restart(reconnectionToken: UUID().uuidString.lowercased())
            }
                .navigationTitle(Text(verbatim: request.title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(CoderColor.surfacePrimary, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) {
                            host.stop()
                            onClose()
                        }
                    }
                }
        }
        .task {
            let forward = await portForward()
            host.portForward = { forward }
        }
    }
}
