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

    /// A panel at full size hides the message field. A terminal keeps its keyboard.
    func endTyping() { composer.endTyping() }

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

/// Overview's attachments, with their own presenter so the viewer
/// covers the panel's list rather than the transcript's.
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
    private let isLoaded: Bool
    private let attachments: PanelAttachments?
    private let overview: (any ChatOverviewConversation)?
    private let automations: ChatOverviewAutomations?
    private let project: ChatOverviewProject?
    private let onViewWorkspace: ((Workspace) -> Void)?
    private let onOpenChat: ((String) -> Void)?
    @ViewBuilder let conversation: (Binding<Bool>) -> Conversation

    @SceneStorage private var prefersOpen: Bool
    @SceneStorage(PanelPreference.widthKey) private var storedWidth = InspectorPlacement.defaultWidth
    @SceneStorage(PanelPreference.expandedKey) private var expanded = false
    @Environment(\.panelReplacement) private var replacement
    @Environment(\.chatShift) private var chatShift
    @Environment(\.isPresented) private var isPresented
    @Environment(\.dismiss) private var dismiss
    @Environment(\.toggleInspector) private var toggleInspector
    @Environment(\.inspectorFocused) private var inspectorFocused
    /// On compact a saved open state is suppressed until the user toggles.
    @State private var localSheet: Bool
    /// Large by default (docs/11).
    @State private var detent: PresentationDetent
    @State private var layoutBox = LayoutBox()
    @State private var hostWidth = 0.0
    @State private var safeBottom: CGFloat = 0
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
        isLoaded: Bool = true,
        openFile: String? = nil,
        attachments: PanelAttachments? = nil,
        overview: (any ChatOverviewConversation)? = nil,
        automations: ChatOverviewAutomations? = nil,
        project: ChatOverviewProject? = nil,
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
        self.isLoaded = isLoaded
        self.attachments = attachments
        self.overview = overview
        self.automations = automations
        self.project = project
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
        PanelSplit(
            showsPanel: showsPanel, replacement: replacement, preferredWidth: preferredWidth, expanded: isExpanded
        ) {
            // The chat takes its new width in one layout pass and slides from
            // where it was by an offset; an animated width would lay a long
            // transcript out on every frame.
            conversation(isRegular ? $prefersOpen : compactBinding)
                .transaction(value: showsPanel) { $0.animation = nil }
                .offset(x: conversationOffset)
                .shifts(chatShift)
                .opacity(showsPanel && isExpanded ? 0 : 1)
                .accessibilityHidden(showsPanel && isExpanded)
                // The hidden navigation bar leaves VoiceOver's scrub without a way back.
                .accessibilityElement(children: .contain)
                .accessibilityAction(.escape) { if isPresented { dismiss() } }
            if showsPanel {
                panelCard
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    // Above the chat while it leaves, too.
                    .zIndex(1)
            }
        }
        .animation(.default, value: showsPanel)
        .animation(reduceMotion ? nil : .default, value: isExpanded)
        .animation(reduceMotion ? nil : .default, value: isTypingBesidePreview)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { hostWidth = $0 }
        // At full size the chat is hidden, and the navigation stack is black in dark mode.
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .background { FullSizeBackSwipe(isFull: showsPanel && isExpanded) { expanded = false } }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
        .onChange(of: toggleInspector) {
            if isRegular { prefersOpen.toggle() } else { compactBinding.wrappedValue.toggle() }
        }
        .onChange(of: prefersOpen) { _, open in
            if !open { expanded = false }
            guard isRegular, !reduceMotion else { return }
            let host = replacement?.hostWidth ?? CGFloat(hostWidth)
            let width = InspectorPlacement(hostWidth: host, preferredWidth: preferredWidth, expanded: false).width
            // Half of what comes or goes beside it: a centred column starts where it was.
            let shift = (width + (replacement?.leadingWidth ?? 0)) / 2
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
                closeSheet: { compactBinding.wrappedValue = false }
            ) { bridge.focusComposer() }
                .attachmentPresentation(attachments?.presenter)
                .presentationDetents([.large, .medium], selection: $detent)
                .presentationBackground(CoderColor.surfacePrimary)
        }
        .sheet(item: $panel.portsSheet) { ports in
            PortsSheet(model: ports)
        }
        .onChange(of: isVisible && isRegular && !expanded && scenePhase != .background, initial: true) { _, isBeside in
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
            let sheet = compactBinding
            bridge.willFocus = { [$expanded] in
                sheet.wrappedValue = false
                $expanded.wrappedValue = false
            }
        }
        .onChange(of: expanded) { _, expands in
            if expands { bridge.endTyping() }
        }
        .onChange(of: expanded && panel.previewNeedsAddress, initial: true) { _, ends in
            if ends { expanded = false }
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
        .onChange(of: showsPanel, initial: true) {
            if showsPanel { PanelWarmUp.shared.finish() }
        }
        .task(id: warmsPanel) {
            guard warmsPanel else { return }
            await PanelWarmUp.shared.run { warmUpParts }
        }
        .task(id: runsWatchers ? panel.workspaceID : nil) {
            if runsWatchers { await panel.runWorkspaceWatch() }
        }
        .task(id: runsWatchers ? panel.isAgentConnected : nil) {
            if runsWatchers { await panel.runGitWatcher() }
        }
    }

    /// Only for the card. The phone's sheet gains little, because its time goes to the system's presentation.
    private var warmsPanel: Bool {
        layout == .regular && !prefersOpen && isVisible && isLoaded && scenePhase == .active
    }

    private var warmUpParts: [AnyView] {
        panelView.warmUpParts.map {
            AnyView($0.attachmentPresentation(attachments?.presenter).environment(\.shellLayout, .regular))
        }
    }

    private var isExpanded: Bool { expanded && !panel.previewNeedsAddress }
    private var isFullPreview: Bool { panel.showsFullPreview(isExpanded: expanded) }
    /// The preview then reaches the keyboard.
    private var isTypingBesidePreview: Bool { panel.effectiveTab == .preview && SoftwareKeyboard.shared.isShown }

    private var showsSheet: Binding<Bool> { sheetBinding ?? $localSheet }

    private var compactBinding: Binding<Bool> {
        let sheet = showsSheet
        return Binding {
            sheet.wrappedValue
        } set: { [panel, layoutBox, $prefersOpen] open in
            // SwiftUI also reports a sheet that the shell hid, whose panel comes back.
            guard open || sheet.wrappedValue else { return }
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
                panel.leavePages()
            }
        }
    }

    /// A scene also saves a default it never changed. 340 pt was the one before the panel was a card.
    private var preferredWidth: CGFloat {
        storedWidth == 340 ? InspectorPlacement.defaultWidth : storedWidth
    }

    private var placement: InspectorPlacement {
        InspectorPlacement(hostWidth: hostWidth, preferredWidth: preferredWidth, expanded: isExpanded)
    }

    /// A page that reached into the safe area would leave a strip free there.
    private var cardBottom: CGFloat {
        if isTypingBesidePreview { return 0 }
        return isFullPreview ? max(0, CoderMetrics.space12 - safeBottom) : CoderMetrics.space12
    }

    private var panelView: ChatPanelView {
        ChatPanelView(
            model: panel, isInline: true, summaryAttachments: summaryAttachments,
            overview: overview, automations: automations, project: project,
            onOpenChat: onOpenChat, onViewWorkspace: onViewWorkspace, expanded: $expanded,
            isTyping: isTypingBesidePreview
        ) { bridge.focusComposer() }
    }

    private var panelCard: some View {
        let foot: CGFloat = isTypingBesidePreview ? 0 : 24
        let card = UnevenRoundedRectangle(
            topLeadingRadius: 24, bottomLeadingRadius: foot, bottomTrailingRadius: foot, topTrailingRadius: 24, style: .continuous
        )
        return panelView
            .background(PanelFocusProbeView(box: layoutBox))
            .attachmentPresentation(attachments?.presenter)
            .background(CoderColor.surfaceSecondary)
            .clipShape(card)
            .overlay {
                // A terminal has the color of the page behind the card.
                card.strokeBorder(inspectorFocused ? CoderColor.contentLink : CoderColor.border, lineWidth: inspectorFocused ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .padding(.top, CoderMetrics.space12)
            .padding(.bottom, cardBottom)
            .padding(.leading, isFullPreview ? CoderMetrics.space12 : CoderMetrics.space4)
            .ignoresSafeArea(.container, edges: isFullPreview ? [] : .bottom)
            .overlay(alignment: .leading) {
                if placement.isResizable {
                    PaneDivider(showsLine: false, reset: { storedWidth = InspectorPlacement.defaultWidth }) { delta in
                        storedWidth = InspectorPlacement(
                            hostWidth: hostWidth, preferredWidth: placement.width - delta, expanded: false
                        ).width
                    }
                }
            }
            #if DEBUG
            .onGeometryChange(for: Int.self) { Int($0.size.width.rounded()) } action: { PanelLayoutProbe.widths.insert($0) }
            #endif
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
/// its width and its place over the chat's edge.
private struct PanelSplit: Layout {
    var showsPanel: Bool
    /// The list comes and goes one pass after the panel. This has the width to come.
    var replacement: PanelReplacement?
    var preferredWidth: CGFloat
    var expanded: Bool

    struct Widths {
        /// The panel's when it was last open.
        var panel: CGFloat?
        /// The chat's beside the panel. It keeps it where full size also takes the list's place.
        var chat: CGFloat?
    }

    func makeCache(subviews: Subviews) -> Widths { Widths() }
    func updateCache(_ cache: inout Widths, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Widths) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Widths) {
        let placement = InspectorPlacement(hostWidth: replacement?.hostWidth ?? bounds.width, preferredWidth: preferredWidth, expanded: expanded)
        if showsPanel { cache.panel = placement.width }
        if showsPanel, !expanded || cache.chat == nil { cache.chat = placement.chatWidth }
        let panel = cache.panel ?? placement.width
        let alone = replacement.map { min(bounds.width, $0.hostWidth - $0.leadingWidth) } ?? bounds.width
        subviews.first?.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: showsPanel ? cache.chat : alone, height: bounds.height)
        )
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
    static let expandedKey = "agents.right-panel-expanded"
}

/// The chat whose panel the full size belongs to. Who opens another one wants to read it.
struct FullSizeChat {
    /// A restored window starts with its saved chat.
    var id: String?

    /// True when another chat is on screen. Pages without a chat change nothing, so that Back from a
    /// workspace finds the chat as it was.
    mutating func isReplaced(by chatID: String?) -> Bool {
        guard let chatID else { return false }
        defer { id = chatID }
        return id != chatID
    }
}
