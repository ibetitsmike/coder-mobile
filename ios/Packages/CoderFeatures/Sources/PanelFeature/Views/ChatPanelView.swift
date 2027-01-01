import CoderModels
import DesignKit
import SwiftUI

/// The right panel (docs/10 screen 12): a compact sheet with its own
/// navigation stack, or the conversation's trailing pane on regular width.
public struct ChatPanelView: View {
    @Bindable var model: ChatPanelModel
    @Environment(\.inspectorFocused) private var inspectorFocused
    @FocusState private var pickerFocused: Bool
    let isInline: Bool
    let onReview: @MainActor () -> Void
    let summaryAttachments: AnyView?
    let overview: (any ChatOverviewConversation)?
    let automations: ChatOverviewAutomations?
    let onViewWorkspace: ((Workspace) -> Void)?
    let onOpenChat: ((String) -> Void)?
    let expanded: Binding<Bool>?
    let closeOverlay: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// `openFile` pushes that file's diff, for the design harness.
    /// `summaryAttachments` renders below the Summary tab's details.
    public init(
        model: ChatPanelModel,
        isInline: Bool,
        openFile: String? = nil,
        summaryAttachments: AnyView? = nil,
        overview: (any ChatOverviewConversation)? = nil,
        automations: ChatOverviewAutomations? = nil,
        onOpenChat: ((String) -> Void)? = nil,
        onViewWorkspace: ((Workspace) -> Void)? = nil,
        expanded: Binding<Bool>? = nil,
        closeOverlay: (() -> Void)? = nil,
        onReview: @escaping @MainActor () -> Void
    ) {
        self.model = model
        self.isInline = isInline
        self.onReview = onReview
        self.summaryAttachments = summaryAttachments
        self.overview = overview
        self.automations = automations
        self.onOpenChat = onOpenChat
        self.onViewWorkspace = onViewWorkspace
        self.expanded = expanded
        self.closeOverlay = closeOverlay
        if let openFile { model.git.openFile = openFile }
    }

    private var path: Binding<[GitFileRoute]> {
        let git = model.git
        return Binding {
            git.openFile.map { [GitFileRoute(name: $0)] } ?? []
        } set: { path in
            git.openFile = path.last?.name
        }
    }

    public var body: some View {
        Group {
            if isInline {
                // The pane sits inside the conversation's navigation stack,
                // and a nested stack renders nothing. Inline diffs need no
                // pushes.
                content
            } else {
                NavigationStack(path: path) {
                    content
                        .toolbar(.hidden, for: .navigationBar)
                        .navigationDestination(for: GitFileRoute.self) { route in
                            FileDiffScreen(model: model.git, fileName: route.name)
                        }
                }
            }
        }
        .onAppear { model.git.reviewComments = onReview }
    }

    private var content: some View {
        VStack(spacing: 8) {
            tabBar
            switch model.effectiveTab {
            case .summary:
                ChatSummaryView(
                    model: model.summary, attachments: summaryAttachments,
                    inspector: isInline || overview != nil ? InspectorOverview(
                        panel: model, conversation: overview,
                        automations: automations.map { value in
                            var value = value
                            let open = value.open
                            value.open = { id in
                                closeOverlay?()
                                open(id)
                            }
                            return value
                        },
                        onOpenChat: onOpenChat.map { open in
                            { id in
                                closeOverlay?()
                                open(id)
                            }
                        },
                        onViewWorkspace: onViewWorkspace.map { open in
                            { workspace in
                                closeOverlay?()
                                open(workspace)
                            }
                        },
                        attachmentBrowser: summaryAttachments
                    ) : nil
                )
                .frame(maxWidth: isInline ? 720 : .infinity)
            case .git:
                GitPanelView(model: model.git, isInline: isInline)
            case .terminal:
                TerminalPanelView(model: model)
            case .preview:
                PreviewPanelView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(CoderColor.surfacePrimary)
        .task(id: model.portsAgentID) { await model.runPorts() }
    }

    private var picker: some View {
        Picker(L10n.string("panel.tabs"), selection: Binding { model.effectiveTab } set: {
            // Choosing the segment opens the preview that it shows.
            if $0 == .preview, let preview = model.activePreview { model.selectPreview(preview.id) } else { model.tab = $0 }
        }) {
            ForEach(model.tabs, id: \.self) { tab in
                Text(isInline && tab == .summary ? L10n.string("overview.title") : tab.title).tag(tab)
            }
        }
        .focused($pickerFocused)
        .onChange(of: inspectorFocused) { pickerFocused = inspectorFocused }
        .onChange(of: model.terminalPickerFocusRequest) { pickerFocused = true }
    }

    @ViewBuilder
    private var tabBar: some View {
        if isInline {
            VStack(spacing: 0) {
                if dynamicTypeSize.isAccessibilitySize {
                    picker.pickerStyle(.menu)
                } else {
                    picker.pickerStyle(.segmented)
                        .frame(minHeight: CoderMetrics.touchTarget)
                }
                HStack(spacing: 8) {
                    AddPanelMenu(model: model, isInline: true)
                        .buttonStyle(.plain)
                        .hoverEffect(.highlight)
                    Spacer(minLength: 0)
                    if let expanded {
                        Button {
                            expanded.wrappedValue.toggle()
                        } label: {
                            Label(
                                L10n.string(expanded.wrappedValue ? "panel.collapse" : "panel.expand"),
                                systemImage: expanded.wrappedValue ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                            )
                            .labelStyle(.iconOnly)
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L10n.string(expanded.wrappedValue ? "panel.collapse" : "panel.expand"))
                        .hoverEffect(.highlight)
                    }
                    if let closeOverlay {
                        Button(action: closeOverlay) {
                            Label(L10n.string("panel.close"), systemImage: "xmark")
                                .labelStyle(.iconOnly)
                                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L10n.string("panel.close"))
                        .hoverEffect(.highlight)
                    }
                }
                Divider()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        } else {
            HStack(spacing: 12) {
                picker.pickerStyle(.segmented).controlSize(.extraLarge)
                AddPanelMenu(model: model, isInline: false)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
        }
    }
}

/// "Add panel" (`AP/components/RightPanel/RightPanelAddTabControl.tsx`).
/// Version 1 opens the browser, apps and ports in the system browser and
/// omits "Desktop" and "Debug" (docs/10 screen 14).
private struct AddPanelMenu: View {
    let model: ChatPanelModel
    let isInline: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        Menu {
            if let url = model.browserURL {
                Button { openURL(url) } label: { Label(L10n.string("panel.browser"), systemImage: "globe") }
                    .disabled(!model.isRunning)
                Divider()
            }
            if model.hasTerminal {
                Button(action: model.newTerminal) { Label(L10n.string("panel.newTerminal"), systemImage: "apple.terminal") }
                    .disabled(!model.canCreateTerminal)
            }
            let apps = model.apps
            if !apps.isEmpty {
                Section {
                    ForEach(apps) { item in
                        appButton(item)
                    }
                }
            }
            if model.canShowPorts {
                let ports = model.ports
                Section(ports.isEmpty ? L10n.string("panel.ports") : L10n.format("panel.ports.count", ports.count)) {
                    if ports.isEmpty {
                        Text(L10n.string("panel.noPorts"))
                    }
                    ForEach(ports) { port in
                        Button {
                            if let url = port.url { openURL(url) }
                        } label: {
                            Text(L10n.format("panel.port", String(port.port)))
                            if !port.processName.isEmpty { Text(verbatim: port.processName) }
                            Image(systemName: "arrow.up.right.square")
                        }
                        .disabled(port.url == nil || !model.isRunning)
                    }
                }
            }
        } label: {
            if isInline {
                Label(L10n.string("panel.addPanel"), systemImage: "plus")
                    .labelStyle(.titleAndIcon)
                    .coderTextStyle(.callout)
                    .frame(minHeight: CoderMetrics.touchTarget)
                    .contentShape(Rectangle())
            } else {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 44, height: 44)
            }
        }
        .accessibilityLabel(L10n.string("panel.addPanel"))
    }

    @ViewBuilder
    private func appButton(_ item: PanelAppItem) -> some View {
        switch item.action {
        case .terminal:
            Button { model.openCommandApp(item.app) } label: { Label(item.label, systemImage: "apple.terminal") }
                .disabled(!model.isRunning)
        case .open(let url):
            Button { openURL(url) } label: { Label(item.label, systemImage: "arrow.up.right.square") }
                .disabled(!model.isRunning)
        case .blocked:
            BlockedAppButton(item: item)
        }
    }
}
