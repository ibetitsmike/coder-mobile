import CoderModels
import SwiftUI
import UIKit

/// The workspace pill's menu (`AP/components/WorkspacePill.tsx:167-280`),
/// which the phone opens from the conversation subtitle (docs/12 D22).
/// VS Code and VS Code Insiders are left out: no app on iOS takes their
/// `vscode://` links. The conversation adds "Detach workspace".
public struct WorkspacePillMenuItems: View {
    let model: ChatPanelModel
    let onTerminal: () -> Void
    let onViewWorkspace: () -> Void
    @Environment(\.openURL) private var openURL

    /// `onTerminal` opens the panel; the model has switched it to its
    /// Terminal tab first.
    public init(model: ChatPanelModel, onTerminal: @escaping () -> Void, onViewWorkspace: @escaping () -> Void) {
        self.model = model
        self.onTerminal = onTerminal
        self.onViewWorkspace = onViewWorkspace
    }

    public var body: some View {
        let apps = model.pillApps
        let isRunning = model.isRunning
        if model.agent != nil, !apps.isEmpty || model.hasWebTerminal || model.canShowPorts {
            Section {
                ForEach(apps) { item in
                    appButton(item)
                }
                if model.hasWebTerminal {
                    Button(L10n.string("pill.terminal"), systemImage: "apple.terminal") {
                        model.showTerminal()
                        onTerminal()
                    }
                    .disabled(!isRunning)
                }
                if model.canShowPorts {
                    ports.disabled(!isRunning)
                }
            }
        }
        Section {
            if let command = model.sshCommand {
                Button(L10n.string("pill.copySSH"), systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = command
                }
            }
            Button(L10n.string("pill.viewWorkspace"), systemImage: "display", action: onViewWorkspace)
        }
    }

    @ViewBuilder
    private func appButton(_ item: PanelAppItem) -> some View {
        switch item.action {
        case .terminal:
            Button(item.label, systemImage: "apple.terminal") {
                model.openCommandApp(item.app)
                onTerminal()
            }
            .disabled(!model.isRunning)
        case .open(let url):
            Button(item.label, systemImage: "arrow.up.right.square") { openURL(url) }
                .disabled(!model.isRunning)
        case .blocked:
            BlockedAppButton(item: item)
        }
    }

    /// `PortsMenuItem` (`WorkspacePillPorts.tsx:60-110`).
    private var ports: some View {
        Menu {
            let listening = model.pillListeningPorts
            if !listening.isEmpty {
                Section(L10n.string("pill.listeningPorts")) {
                    ForEach(listening, content: portButton)
                }
            }
            if model.pillHasNoPorts {
                Text(L10n.string("panel.noPorts"))
            }
            let shared = model.pillSharedPorts
            if !shared.isEmpty {
                Section(L10n.string("pill.sharedPorts")) {
                    ForEach(shared, content: portButton)
                }
            }
            Section {
                Button(L10n.string("pill.manageSharing"), systemImage: "square.and.arrow.up") { model.showPortsSheet() }
            }
        } label: {
            Label(
                model.pillPortCount.map { L10n.format("panel.ports.count", $0) } ?? L10n.string("panel.ports"),
                systemImage: "network"
            )
        }
        .task { await model.refreshPillPorts() }
    }

    private func portButton(_ port: PillPort) -> some View {
        Button {
            if let url = port.url { openURL(url) }
        } label: {
            Text(verbatim: String(port.port))
            if !port.detail.isEmpty { Text(verbatim: port.detail) }
            Image(systemName: port.systemImage)
        }
        .disabled(port.url == nil)
    }
}

/// The menu row of an app that does not open from here, with the reason as
/// its second line.
struct BlockedAppButton: View {
    let item: PanelAppItem

    var body: some View {
        Button {} label: {
            Text(verbatim: item.label)
            Text(L10n.string("panel.app.blocked"))
            Image(systemName: "lock")
        }
        .disabled(true)
    }
}
