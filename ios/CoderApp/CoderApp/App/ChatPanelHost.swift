import CoderModels
import ConversationFeature
import DesignKit
import PanelFeature
import PortsFeature
import SwiftUI

/// Connects the right panel to the conversation's composer, since feature
/// packages do not import each other.
@MainActor
final class ComposerPanelBridge: PanelComposer {
    private let composer: ComposerModel
    /// Dismisses a sheet or overlay before the composer takes focus.
    var willFocus: () -> Void = {}

    init(composer: ComposerModel) {
        self.composer = composer
    }

    var panelDraftText: String { composer.text }
    var pendingLineCommentCount: Int { composer.lineCommentCount }

    func panelInsertText(_ text: String) {
        composer.insertText(text)
    }

    func addLineComment(_ comment: DiffLineComment) {
        composer.addLineComment(ComposerLineComment(
            fileName: comment.fileName,
            startLine: comment.startLine,
            endLine: comment.endLine,
            content: comment.content,
            text: comment.text
        ))
    }

    func focusComposer() {
        willFocus()
        composer.requestFocus()
    }
}

/// The conversation subtitle's workspace menu over the panel's workspace
/// (docs/12 D22). "Terminal" opens the panel on its Terminal tab.
@MainActor
func conversationWorkspaceMenu(
    panel: ChatPanelModel,
    isPanelOpen: Binding<Bool>,
    onViewWorkspace: @escaping (Workspace) -> Void
) -> ConversationWorkspaceMenu? {
    guard let status = panel.workspacePill, let name = panel.workspaceName, let workspace = panel.workspace.workspace else { return nil }
    return ConversationWorkspaceMenu(
        name: name,
        systemImage: status.systemImage,
        statusLabel: status.label,
        items: AnyView(WorkspacePillMenuItems(
            model: panel,
            onTerminal: { isPanelOpen.wrappedValue = true },
            onViewWorkspace: { onViewWorkspace(workspace) }
        ))
    )
}

/// The Summary tab's attachments, with their own presenter so Quick Look's
/// swipe covers the panel's list rather than the transcript's.
struct PanelAttachments {
    let model: AttachmentsBrowserModel
    let presenter: AttachmentPresenter

    @MainActor
    init(conversation: ConversationModel, loader: AttachmentLoader) {
        model = AttachmentsBrowserModel(conversation: conversation)
        presenter = AttachmentPresenter(loader: loader)
    }
}

@MainActor
final class ConversationOverviewBridge: ChatOverviewConversation {
    private let conversation: ConversationModel
    private let browser: AttachmentsBrowserModel

    init(conversation: ConversationModel, browser: AttachmentsBrowserModel) {
        self.conversation = conversation
        self.browser = browser
    }

    var overviewRepository: URL? { conversation.chat?.transcriptRepository }

    var hasCompleteAttachments: Bool { browser.isComplete }

    var overviewAttachments: [ChatOverviewAttachment] {
        browser.overviewFiles.kept.map {
            ChatOverviewAttachment(id: $0.id, name: attachmentDisplayName(mediaType: $0.file.mediaType, name: $0.file.name))
        }
    }

    var earlierAttachmentsKey: Int64? { browser.oldestLoadedMessageID }
    var isLoadingEarlierAttachments: Bool { browser.isLoadingEarlier }
    var earlierAttachmentsFailed: Bool { browser.earlierFailed }
    func loadEarlierAttachments() async { await browser.loadEarlier() }
    var subagentStatusOverrides: [String: ChatStatus] { conversation.store?.state.subagentStatusOverrides ?? [:] }
}

/// The conversation with its right panel (docs/07 section 7.1, docs/11):
/// a sheet on compact, a trailing pane of adjustable width on regular.
struct ConversationWithPanel<Conversation: View>: View {
    @Bindable var panel: ChatPanelModel
    let bridge: ComposerPanelBridge
    /// The pushed file of a sheet opened at launch, for the design harness.
    var openFile: String?
    /// The compact sheet's state, owned above the layout so a fold can turn
    /// the open sidebar into the sheet (docs/11).
    private let sheetBinding: Binding<Bool>?
    private let runsWatchers: Bool
    private let attachments: PanelAttachments?
    private let overview: (any ChatOverviewConversation)?
    private let automations: ChatOverviewAutomations?
    private let onViewWorkspace: ((Workspace) -> Void)?
    private let onOpenChat: ((String) -> Void)?
    @ViewBuilder let conversation: (Binding<Bool>) -> Conversation

    @SceneStorage private var prefersOpen: Bool
    @SceneStorage(PanelPreference.widthKey) private var storedWidth = InspectorPlacement.defaultWidth
    @SceneStorage("agents.right-panel-expanded") private var expanded = false
    @Environment(\.windowWidth) private var windowWidth
    @Environment(\.toggleInspector) private var toggleInspector
    @Environment(\.inspectorFocused) private var inspectorFocused
    /// On compact a saved open state is suppressed until the user toggles.
    @State private var localSheet: Bool
    /// Large by default (docs/11).
    @State private var detent: PresentationDetent
    @State private var layoutBox = LayoutBox()
    @State private var hostWidth = 0.0
    @State private var conversationOffset = 0.0
    @State private var isVisible = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `showsSheet` and `runsWatchers: false` are for the shell, which keeps
    /// both above the layout; the harness lets the view own them.
    init(
        panel: ChatPanelModel,
        bridge: ComposerPanelBridge,
        opensSheet: Bool = false,
        showsSheet: Binding<Bool>? = nil,
        runsWatchers: Bool = true,
        openFile: String? = nil,
        attachments: PanelAttachments? = nil,
        overview: (any ChatOverviewConversation)? = nil,
        automations: ChatOverviewAutomations? = nil,
        onOpenChat: ((String) -> Void)? = nil,
        onViewWorkspace: ((Workspace) -> Void)? = nil,
        detent: PresentationDetent = .large,
        @ViewBuilder conversation: @escaping (Binding<Bool>) -> Conversation
    ) {
        self.panel = panel
        self.bridge = bridge
        self.openFile = openFile
        self.sheetBinding = showsSheet
        self.runsWatchers = runsWatchers
        self.attachments = attachments
        self.overview = overview
        self.automations = automations
        self.onOpenChat = onOpenChat
        self.onViewWorkspace = onViewWorkspace
        _prefersOpen = SceneStorage(wrappedValue: opensSheet, PanelPreference.openKey)
        self.conversation = conversation
        _localSheet = State(initialValue: opensSheet)
        _detent = State(initialValue: detent)
    }

    private var summaryAttachments: AnyView? {
        attachments.map { AnyView(ChatSummaryAttachments(model: $0.model, inOverview: overview != nil || layout == .regular)) }
    }

    var body: some View {
        let isRegular = layout == .regular
        let showsPanel = isRegular && prefersOpen
        let overlaysChat = showsPanel && placement.isOverlay
        PanelSplit(showsPanel: showsPanel, windowWidth: windowWidth, preferredWidth: storedWidth, expanded: expanded) {
            // The chat takes its new width in one layout pass and slides from
            // where it was by an offset; an animated width would lay a long
            // transcript out on every frame.
            conversation(isRegular ? $prefersOpen : compactBinding)
                .transaction(value: showsPanel) { $0.animation = nil }
                .offset(x: conversationOffset)
                .accessibilityHidden(overlaysChat)
                .overlay {
                    if overlaysChat {
                        Color.black.opacity(0.18)
                            .contentShape(Rectangle())
                            .onTapGesture { prefersOpen = false }
                            .accessibilityHidden(true)
                    }
                }
            if showsPanel {
                ChatPanelView(
                    model: panel, isInline: true, summaryAttachments: summaryAttachments,
                    overview: overview, automations: automations,
                    onOpenChat: onOpenChat, onViewWorkspace: onViewWorkspace, expanded: $expanded,
                    closeOverlay: overlaysChat ? { prefersOpen = false } : nil
                ) { bridge.focusComposer() }
                    .background(PanelFocusProbeView(box: layoutBox))
                    .attachmentPresentation(attachments?.presenter)
                    .overlay {
                        if inspectorFocused {
                            Rectangle().strokeBorder(CoderColor.contentLink, lineWidth: 2).allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .leading) {
                        if !expanded {
                            PaneDivider(reset: { storedWidth = InspectorPlacement.defaultWidth }) { delta in
                                let next = InspectorPlacement(
                                    windowWidth: windowWidth, hostWidth: hostWidth,
                                    preferredWidth: placement.width - delta, expanded: false
                                )
                                storedWidth = max(PaneMetrics.minimumInspector, next.width)
                            }
                        }
                    }
                    #if DEBUG
                    .onGeometryChange(for: Int.self) { Int($0.size.width.rounded()) } action: { PanelLayoutProbe.widths.insert($0) }
                    #endif
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    // Above the chat while it leaves, too.
                    .zIndex(1)
            }
        }
        .animation(.default, value: showsPanel)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { hostWidth = $0 }
        .onChange(of: toggleInspector) {
            if isRegular { prefersOpen.toggle() } else { compactBinding.wrappedValue.toggle() }
        }
        .onChange(of: prefersOpen) { _, open in
            let wasOverlay = placement.isOverlay
            if !open { expanded = false }
            guard isRegular, !wasOverlay, !reduceMotion else { return }
            // Half the panel's width: a centred column starts where it was.
            let shift = placement.width / 2
            var start = Transaction(animation: nil)
            start.disablesAnimations = true
            withTransaction(start) { conversationOffset = open ? shift : -shift }
            // The next turn, so the start offset renders before it animates.
            DispatchQueue.main.async {
                withAnimation(.default) { conversationOffset = 0 }
            }
        }
        .sheet(isPresented: isRegular ? .constant(false) : compactBinding) {
            ChatPanelView(
                model: panel, isInline: false, openFile: openFile, summaryAttachments: summaryAttachments,
                overview: overview, automations: automations,
                onOpenChat: onOpenChat, onViewWorkspace: onViewWorkspace,
                closeOverlay: { compactBinding.wrappedValue = false }
            ) { bridge.focusComposer() }
                .attachmentPresentation(attachments?.presenter)
                .presentationDetents([.large, .medium], selection: $detent)
                .presentationBackground(CoderColor.surfacePrimary)
        }
        .sheet(item: $panel.portsSheet) { ports in
            PortsSheet(model: ports)
        }
        .onChange(of: isVisible && isRegular && !placement.isOverlay && scenePhase != .background, initial: true) { _, isBeside in
            layoutBox.isBesideChat = isBeside
        }
        .onDisappear {
            isVisible = false
            layoutBox.isBesideChat = false
        }
        .onAppear {
            isVisible = true
            panel.host = layoutBox
            layoutBox.isRegular = isRegular
            let sheet = showsSheet
            bridge.willFocus = { [layoutBox, $prefersOpen] in
                sheet.wrappedValue = false
                if layoutBox.overlaysChat { $prefersOpen.wrappedValue = false }
            }
        }
        .onChange(of: overlaysChat, initial: true) { _, overlays in
            layoutBox.overlaysChat = overlays
        }
        // An opened preview shows the panel, the compact sheet at full
        // height even when it was already open at medium.
        .onChange(of: panel.focusRequest) {
            if isRegular {
                prefersOpen = true
            } else {
                detent = .large
                compactBinding.wrappedValue = true
            }
        }
        .onChange(of: isRegular) { _, regular in
            layoutBox.isRegular = regular
            if regular {
                showsSheet.wrappedValue = false
            } else if prefersOpen {
                detent = .large
                showsSheet.wrappedValue = true
            }
        }
        .task(id: runsWatchers ? panel.workspaceID : nil) {
            if runsWatchers { await panel.runWorkspaceWatch() }
        }
        .task(id: runsWatchers ? panel.isAgentConnected : nil) {
            if runsWatchers { await panel.runGitWatcher() }
        }
    }

    private var showsSheet: Binding<Bool> { sheetBinding ?? $localSheet }

    private var compactBinding: Binding<Bool> {
        let sheet = showsSheet
        return Binding {
            sheet.wrappedValue
        } set: { [panel, layoutBox, $prefersOpen] open in
            sheet.wrappedValue = open
            guard !open else {
                $prefersOpen.wrappedValue = true
                return
            }
            // An unfold dismisses the sheet through this binding before the
            // layout change lands; only a dismissal that leaves the window
            // compact closes the panel and forgets its pushed diff.
            Task { @MainActor in
                guard !layoutBox.isRegular else { return }
                $prefersOpen.wrappedValue = false
                panel.git.openFile = nil
            }
        }
    }

    private var placement: InspectorPlacement {
        InspectorPlacement(windowWidth: windowWidth, hostWidth: hostWidth, preferredWidth: storedWidth, expanded: expanded)
    }
}

/// Marks the panel's place in the window for `LayoutBox.panelHasFocus`.
private struct PanelFocusProbeView: UIViewRepresentable {
    let box: LayoutBox

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        box.panelView = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// The chat and, while it shows, the panel at the trailing edge, both sized
/// from the offered width in the same pass. A panel that is sliding out keeps
/// its place over the chat's edge instead of taking width from it.
private struct PanelSplit: Layout {
    var showsPanel: Bool
    var windowWidth: CGFloat
    var preferredWidth: CGFloat
    var expanded: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placement = InspectorPlacement(
            windowWidth: windowWidth, hostWidth: bounds.width, preferredWidth: preferredWidth, expanded: expanded
        )
        let panel = placement.width
        let chat = showsPanel && !placement.isOverlay ? bounds.width - panel : bounds.width
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: chat, height: bounds.height))
        for subview in subviews.dropFirst() {
            subview.place(
                at: CGPoint(x: bounds.maxX - panel, y: bounds.minY),
                proposal: ProposedViewSize(width: panel, height: bounds.height)
            )
        }
    }
}

/// The current layout, readable from a binding's setter after the fact and
/// by the panel's model.
@MainActor
private final class LayoutBox: ChatPanelHosting {
    var isRegular = false
    var overlaysChat = false
    var isBesideChat = false
    weak var panelView: UIView?

    /// SwiftUI's focus does not cover the terminal or a preview's page, so
    /// this looks for the first responder.
    var panelHasFocus: Bool {
        guard let panelView, let window = panelView.window, let responder = Self.firstResponder(in: window) else { return false }
        let frame = responder.convert(responder.bounds, to: nil)
        return panelView.convert(panelView.bounds, to: nil).contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    private static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        return view.subviews.lazy.compactMap(firstResponder).first
    }
}

/// Per-window state shared by the panel host and the shell.
enum PanelPreference {
    static let openKey = "agents.right-panel-open"
    static let widthKey = "agents.right-panel-width"
}
