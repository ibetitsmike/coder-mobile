import CoderAPI
import CoderModels
import DesignKit
import SwiftUI

/// The "Open ports" popover (`PortForwardButton.tsx:216-656`) as a sheet;
/// the "Share port" form pushes inside it (DECISIONS P24).
public struct PortsSheet: View {
    @Bindable var model: PortsModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: PortsModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            List {
                if let error = model.mutationErrorText {
                    Section {
                        PortsErrorText(title: error.title, detail: error.detail)
                    }
                }
                listeningSection
                sharedSection
            }
            .navigationTitle(L10n.string("ports.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            .refreshable { await model.retryShares() }
        }
        // At accessibility sizes half a screen held about one and a half
        // controls.
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    // MARK: Listening ports

    private var listeningSection: some View {
        Section {
            Picker(
                selection: Binding(get: { model.listeningProtocol }, set: { model.setListeningProtocol($0) })
            ) {
                ForEach(PortsModel.protocols, id: \.self) { option in
                    Text(verbatim: PortsModel.protocolLabel(option)).tag(option)
                }
            } label: {
                Text(L10n.string("ports.protocol"))
            }
            .pickerStyle(.menu)
            portField
            if let message = model.emptyMessage {
                Text(verbatim: message)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            ForEach(model.filteredPorts, id: \.port) { port in
                listeningRow(port)
            }
            if !model.hasLoadedListeningPorts {
                ProgressView().frame(maxWidth: .infinity)
            }
        } header: {
            Text(L10n.string("ports.listening"))
        } footer: {
            Text(L10n.string("ports.listening.help"))
        }
    }

    private var portField: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        return layout {
            TextField(L10n.string("ports.filter"), text: $model.query)
                .keyboardType(.numberPad)
                .accessibilityLabel(L10n.string("ports.port"))
            Button {
                if let url = model.connectURL { openURL(url) }
            } label: {
                HStack(spacing: CoderMetrics.space8) {
                    Image(systemName: "arrow.up.right.square")
                        .accessibilityHidden(true)
                    Text(L10n.string("ports.connect"))
                        .lineLimit(1)
                }
                .fixedSize()
            }
            .buttonStyle(.bordered)
            .disabled(model.connectURL == nil)
        }
    }

    private func listeningRow(_ port: WorkspaceAgentListeningPort) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            Button {
                if let url = model.listeningURL(port.port) { openURL(url) }
            } label: {
                PortRowLabel(
                    systemImage: "dot.radiowaves.left.and.right",
                    port: port.port,
                    detail: port.processName.isEmpty ? nil : port.processName
                )
            }
            .buttonStyle(.plain)
            if model.pendingPort == port.port {
                ProgressView()
            }
            if model.showsShareControls {
                Button {
                    Task { await model.share(port) }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(model.isChangePending)
                .accessibilityLabel(L10n.format("ports.share.port", String(port.port)))
            }
        }
    }

    // MARK: Shared ports

    @ViewBuilder
    private var sharedSection: some View {
        Section {
            if model.template == nil {
                ProgressView().frame(maxWidth: .infinity)
            } else if model.canSharePorts {
                if let shares = model.sharedPorts {
                    ForEach(shares, id: \.port) { share in
                        SharedPortRow(model: model, share: share) { url in openURL(url) }
                    }
                } else if let error = model.sharesState.error {
                    PortsErrorText(title: errorMessage(error, fallback: L10n.string("ports.error.fallback")), detail: errorDetail(error))
                    Button(L10n.string("ports.retry")) { Task { await model.retryShares() } }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if model.showsShareControls {
                    NavigationLink {
                        ShareForm(model: model)
                    } label: {
                        Label(L10n.string("ports.form.title"), systemImage: "plus")
                    }
                    .disabled(model.isChangePending)
                }
            }
        } header: {
            Text(L10n.string("ports.shared"))
        } footer: {
            if model.template != nil {
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    Text(L10n.string(model.canSharePorts ? "ports.shared.help" : "ports.shared.disabled"))
                    if let note = model.levelLimitNote {
                        Text(verbatim: note)
                    }
                }
            }
        }
    }
}

/// A shared port: its level icon and number open it; the protocol and
/// sharing level menus change it, and the level menu ends with Remove.
private struct SharedPortRow: View {
    let model: PortsModel
    let share: WorkspaceAgentPortShare
    let open: (URL) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space8))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
        layout {
            HStack(spacing: CoderMetrics.space12) {
                Button {
                    if let url = model.url(share) { open(url) }
                } label: {
                    PortRowLabel(systemImage: PortsModel.levelImage(share.shareLevel), port: share.port, detail: nil)
                }
                .buttonStyle(.plain)
                if model.pendingPort == share.port {
                    ProgressView()
                }
            }
            if model.showsShareControls {
                let menus = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
                    : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
                menus {
                    protocolMenu
                    levelMenu
                }
            } else {
                SeparatedText("\(PortsModel.protocolLabel(share.shareProtocol))\(SeparatedText.separator)\(PortsModel.levelLabel(share.shareLevel))")
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }

    private var protocolMenu: some View {
        Menu {
            ForEach(PortsModel.protocols, id: \.self) { option in
                Toggle(isOn: Binding(
                    get: { option == share.shareProtocol },
                    set: { if $0 { Task { await model.setProtocol(option, for: share) } } }
                )) {
                    Text(verbatim: PortsModel.protocolLabel(option))
                }
            }
        } label: {
            MenuValue(text: PortsModel.protocolLabel(share.shareProtocol))
        }
        .disabled(model.isChangePending)
        .accessibilityLabel(L10n.format("ports.protocolFor", String(share.port), PortsModel.protocolLabel(share.shareProtocol)))
    }

    private var levelMenu: some View {
        Menu {
            LevelOptions(model: model, selection: share.shareLevel) { level in
                Task { await model.setLevel(level, for: share) }
            }
            Section {
                Button(role: .destructive) {
                    Task { await model.remove(share) }
                } label: {
                    Label(L10n.string("ports.remove"), systemImage: "trash")
                }
            }
        } label: {
            MenuValue(text: PortsModel.levelLabel(share.shareLevel))
        }
        .disabled(model.isChangePending)
        .accessibilityLabel(L10n.format("ports.levelFor", String(share.port), PortsModel.levelLabel(share.shareLevel)))
    }
}

/// `ShareLevelOptions` (`PortForwardButton.tsx:171-205`): the levels the
/// template does not allow stay listed and disabled.
private struct LevelOptions: View {
    let model: PortsModel
    let selection: WorkspaceAgentPortShareLevel
    let select: (WorkspaceAgentPortShareLevel) -> Void

    var body: some View {
        ForEach(PortsModel.shareLevels, id: \.self) { level in
            Toggle(isOn: Binding(get: { level == selection }, set: { if $0, level != selection { select(level) } })) {
                Label(PortsModel.levelLabel(level), systemImage: PortsModel.levelImage(level))
            }
            .disabled(!model.isAllowed(level))
        }
    }
}

private struct MenuValue: View {
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: text)
                .lineLimit(1)
                .fixedSize()
            Image(systemName: "chevron.up.chevron.down").font(.caption2)
        }
        .foregroundStyle(CoderColor.contentPrimary)
        .frame(minHeight: 32)
        .contentShape(.rect)
    }
}

private struct PortRowLabel: View {
    let systemImage: String
    let port: Int
    let detail: String?
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            Image(systemName: systemImage)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            let text = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
                : AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
            text {
                Text(verbatim: String(port))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .fixedSize()
                if let detail {
                    Text(verbatim: detail)
                        .coderTextStyle(.code, size: 14)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}

private struct PortsErrorText: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            Text(verbatim: title).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.destructive)
            if let detail {
                Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The "Share port" form (`PortForwardButton.tsx:576-656`).
private struct ShareForm: View {
    @Bindable var model: PortsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let error = model.mutationErrorText {
                Section {
                    PortsErrorText(title: error.title, detail: error.detail)
                }
            }
            Section {
                TextField(L10n.string("ports.port"), text: $model.formPort)
                    .keyboardType(.numberPad)
                    .disabled(model.isChangePending)
                Picker(selection: $model.formProtocol) {
                    ForEach(PortsModel.protocols, id: \.self) { option in
                        Text(verbatim: PortsModel.protocolLabel(option)).tag(option)
                    }
                } label: {
                    Text(L10n.string("ports.protocol"))
                }
                .pickerStyle(.menu)
                .disabled(model.isChangePending)
                Menu {
                    LevelOptions(model: model, selection: model.formLevel) { model.formLevelChoice = $0 }
                } label: {
                    HStack {
                        Text(L10n.string("ports.level")).foregroundStyle(CoderColor.contentPrimary)
                        Spacer()
                        MenuValue(text: PortsModel.levelLabel(model.formLevel))
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .disabled(model.isChangePending)
            } footer: {
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    if let error = model.formPortError {
                        Text(verbatim: error)
                            .foregroundStyle(CoderColor.destructive)
                    }
                    if let note = model.levelLimitNote {
                        Text(verbatim: note)
                    }
                }
            }
            Section {
                Button {
                    Task { if await model.submitForm() { dismiss() } }
                } label: {
                    HStack {
                        Label(L10n.string("ports.form.submit"), systemImage: "square.and.arrow.up")
                        if model.isChangePending {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .foregroundStyle(model.canSubmitForm ? CoderColor.contentPrimary : CoderColor.contentDisabled)
                .disabled(!model.canSubmitForm)
            }
        }
        .navigationTitle(L10n.string("ports.form.title"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
