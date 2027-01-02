import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI
import UIKit

/// Builds the chat actions menu items for the top bar menu from the chat
/// and its live status. The Agents feature owns the actions, so the shell
/// passes them in.
public typealias ChatActionsMenuBuilder = @MainActor (Chat, ChatStatus?) -> AnyView

/// The workspace pill, which the phone shows in the subtitle and whose
/// menu opens from there (docs/12 D22). The panel feature builds the
/// items; the conversation adds "Detach workspace".
public struct ConversationWorkspaceMenu {
    public var name: String
    public var systemImage: String
    /// "Workspace {status}".
    public var statusLabel: String
    public var items: AnyView

    public init(name: String, systemImage: String, statusLabel: String, items: AnyView) {
        self.name = name
        self.systemImage = systemImage
        self.statusLabel = statusLabel
        self.items = items
    }
}

/// "Unarchive agent" in place of an archived chat's composer (docs/10
/// screen 10). The Agents feature owns the mutation and its rule.
public struct ConversationUnarchive {
    /// The header menu's rule for offering Unarchive.
    public var isAllowed: @MainActor (Chat) -> Bool
    /// Returns once the request settles; a failure shows its own toast.
    public var perform: @MainActor (Chat) async -> Void

    public init(isAllowed: @escaping @MainActor (Chat) -> Bool, perform: @escaping @MainActor (Chat) async -> Void) {
        self.isAllowed = isAllowed
        self.perform = perform
    }
}

extension EnvironmentValues {
    /// The app lock covers a page without removing it, so what listens or speaks has to end.
    @Entry public var isAppLocked = false
}

extension ShellLayout {
    /// Includes the row gutters so the header, text and composer align.
    var chatColumnWidth: CGFloat { self == .regular ? 720 + 2 * CoderMetrics.space16 : 800 }
}

/// Screen 10, the open conversation (docs/10), with the composer in the
/// bottom safe area inset.
public struct ConversationView: View {
    @State private var model: ConversationModel
    @State private var composer: ComposerModel?
    private let context: ToolPresentationContext
    private let workspaceName: String?
    private let workspaceMenu: ConversationWorkspaceMenu?
    @State private var hostBarBottom: CGFloat?
    @State private var capacityNoticeHeight: CGFloat = 0
    @State private var pinnedHeight: CGFloat = 0
    /// Of the card when it was last shown, so that a card without room stays hidden.
    @State private var pinnedCardHeight: CGFloat = 0
    @State private var typingHeight: CGFloat?
    /// Stays until the message field loses the focus, as the room is larger without the header.
    @State private var headerGivesWay = false
    @State private var screenRoom: ScreenRoom?
    @State private var composerBarInset: CGFloat?
    @State private var confirmsDetach = false
    @State private var transcriptController = TranscriptController()
    @State private var bottomSafeArea: CGFloat = 0
    @State private var topSafeArea: CGFloat = 0
    @State private var attachments: AttachmentPresenter?
    @State private var browser: AttachmentsBrowserModel?
    @State private var voiceMode: VoiceModeModel?
    private let chatActions: ChatActionsMenuBuilder?
    /// Opens a sub-agent's parent; nil shows no parent link.
    private let onOpenParent: ((String) -> Void)?
    private let unarchive: ConversationUnarchive?
    /// The unarchive is optimistic, so the strip and the button stay until
    /// the request settles.
    @State private var isUnarchiving = false
    /// The right panel's open state, when the shell offers the panel.
    private let isPanelOpen: Binding<Bool>?
    /// False when the shell keeps the models alive across layout changes and
    /// runs them itself, so a fold or unfold never restarts the stream
    /// (docs/11).
    private let runsModel: Bool
    @Environment(\.shellLayout) private var layout
    @Environment(\.panelReplacement) private var panelReplacement
    @Environment(\.transcriptScroll) private var transcriptScroll
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    @Environment(\.isAppLocked) private var isAppLocked
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(
        model: ConversationModel,
        composer: ComposerModel? = nil,
        attachments: AttachmentLoader? = nil,
        context: ToolPresentationContext = ToolPresentationContext(),
        workspaceName: String? = nil,
        workspaceMenu: ConversationWorkspaceMenu? = nil,
        chatActions: ChatActionsMenuBuilder? = nil,
        onOpenParent: ((String) -> Void)? = nil,
        unarchive: ConversationUnarchive? = nil,
        isPanelOpen: Binding<Bool>? = nil,
        runsModel: Bool = true,
        voiceMode: VoiceModeModel? = nil
    ) {
        _model = State(initialValue: model)
        _voiceMode = State(initialValue: voiceMode)
        _composer = State(initialValue: composer)
        _attachments = State(initialValue: attachments.map(AttachmentPresenter.init(loader:)))
        self.context = context
        self.workspaceName = workspaceName
        self.workspaceMenu = workspaceMenu
        self.chatActions = chatActions
        self.onOpenParent = onOpenParent
        self.unarchive = unarchive
        self.isPanelOpen = isPanelOpen
        self.runsModel = runsModel
    }

    private static let capacityNoticeID = "capacity-notice"

    private var capacityNoticeLimit: CGFloat? {
        bottomRoom.map { ($0 - ComposerView.roomMargin) / 2 }
    }

    private var hidesNavigationBar: Bool {
        layout == .regular || headerGivesWay || (pinnedHeight > 0 && SoftwareKeyboard.shared.isShown && verticalSizeClass == .compact)
    }

    /// In landscape with the keyboard up the bars can take the room of the message field.
    private var lacksTypingRoom: Bool {
        guard verticalSizeClass == .compact, let bottomRoom else { return false }
        return !ComposerView.fitsCard(0, room: bottomRoom, typingHeight: typingHeight)
    }

    /// Between the bars and the keyboard.
    private var bottomRoom: CGFloat? {
        screenRoom.map { $0.bottom - max($0.top, hostBarBottom ?? $0.top) }
    }

    private var isLoaded: Bool { model.pageState == .loaded }

    /// `isArchived` (`AgentChatPageView.tsx:638-643`, `:706`).
    private var showsArchived: Bool { isLoaded && (model.chat?.archived == true || isUnarchiving) }

    private var hasNotice: Bool {
        showsArchived || (isLoaded && (composer?.modelCatalogError != nil || composer?.unavailableModelNotice != nil))
    }

    /// Rows scrolled under the notices fade out below them, as under the
    /// web's header (`AgentChatPageView.tsx:641-651`), instead of meeting a
    /// hard edge.
    private var noticeFade: some View {
        LinearGradient(
            stops: [
                .init(color: CoderColor.surfacePrimary, location: 0),
                .init(color: CoderColor.surfacePrimary.opacity(0.6), location: 0.4),
                .init(color: CoderColor.surfacePrimary.opacity(0.2), location: 0.7),
                .init(color: CoderColor.surfacePrimary.opacity(0), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: 12)
        .offset(y: 12)
        .allowsHitTesting(false)
    }

    public var body: some View {
        content.frame(maxHeight: .infinity)
        // Regular draws its own header: the stack's bar would span the
        // conversation and the panel beside it (screens 29 and 30). As a
        // bar the transcript scrolls under it behind the scroll edge effect.
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if headerGivesWay { EmptyView() } else if layout == .regular { regularHeader } else if let parent = openableParent { parentStrip(parent) }
                if isLoaded, let composer {
                    if let error = composer.modelCatalogError {
                        // The bar squeezed it ("If you believe thi…").
                        ErrorAlertView(content: error, clampsDetail: true)
                            .padding(.horizontal, layout == .regular ? CoderMetrics.space16 : 12)
                            .frame(maxWidth: layout.chatColumnWidth)
                            .padding(.vertical, CoderMetrics.space8)
                            .background(CoderColor.surfacePrimary, ignoresSafeAreaEdges: [])
                    }
                    if let notice = composer.unavailableModelNotice {
                        UnavailableModelStrip(text: notice)
                    }
                }
                if showsArchived { archivedStrip }
            }
            .overlay(alignment: .bottom) {
                if hasNotice { noticeFade }
            }
            .reportsHostBarBottom($hostBarBottom)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.isOffline, model.shownTranscript != nil {
                OfflineLine(savedAt: model.shownConfirmedAt)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, CoderMetrics.space16)
                    .padding(.vertical, CoderMetrics.space8)
                    .frame(maxWidth: layout.chatColumnWidth)
                    .frame(maxWidth: .infinity)
                    .background(CoderColor.surfacePrimary, ignoresSafeAreaEdges: [])
            }
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { toolbar }
        .toolbar(hidesNavigationBar ? .hidden : .automatic, for: .navigationBar)
        .environment(composer)
        .sheet(item: $browser) { browser in
            NavigationStack {
                AttachmentsBrowserView(model: browser) { messageID in
                    scrollToMessage(messageID)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.string("attachment.done")) { self.browser = nil }
                    }
                }
            }
            .attachmentPresentation(attachments)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // The loading page keeps the composer in place
            // (`AgentChatPageView.tsx:1018-1040`).
            if isLoaded || model.pageState == .loading {
                VStack(spacing: 0) {
                    if let notice = model.queuedForCapacityNotice {
                        QueuedForCapacityCalloutView(notice: notice, deploymentURL: model.deploymentURL)
                            .id(Self.capacityNoticeID)
                            .padding(.horizontal, layout == .regular ? CoderMetrics.space16 : 12)
                            .padding(.vertical, CoderMetrics.space8)
                            .background(CoderColor.surfacePrimary)
                            // At large text sizes the notice alone can be
                            // taller than the room; it keeps half and
                            // scrolls, and the composer has the rest.
                            .scrollsPast(capacityNoticeLimit, keepingInView: Self.capacityNoticeID)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { capacityNoticeHeight = $0 }
                    }
                    if showsArchived {
                        if let unarchive, let chat = model.chat, isUnarchiving || unarchive.isAllowed(chat) {
                            unarchiveButton(unarchive, chat: chat)
                        }
                    } else if let composer {
                        if let notice = composer.readOnlyNotice {
                            ReadOnlyComposerView(model: composer, notice: notice)
                        } else if layout == .regular, let voiceMode {
                            VoiceModeView(model: voiceMode, style: .panel, onClose: closeVoiceMode, onKeyboard: switchToKeyboard)
                        } else {
                            let noticeHeight = model.queuedForCapacityNotice == nil ? 0 : capacityNoticeHeight
                            pinnedQuestion(composer, noticeHeight: noticeHeight)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pinnedHeight = $0 }
                            ComposerView(
                                model: composer, hostBarBottom: hostBarBottom,
                                heightAbove: noticeHeight + pinnedHeight, typingHeight: $typingHeight
                            )
                        }
                    }
                }
                .frame(maxWidth: layout.chatColumnWidth)
                .frame(maxWidth: .infinity)
                .background { ScreenRoomProbe { screenRoom = $0 } }
            }
        }
        // NavigationStack installs its own keyboard region inside the shell.
        .padding(.bottom, composerBarInset ?? 0)
        .ignoresSafeArea(.keyboard, edges: composerBarInset == nil ? [] : .bottom)
        .onPreferenceChange(ComposerBarInset.self) { composerBarInset = $0 }
        .task(id: lacksTypingRoom) {
            // The heights it comes from arrive one after the other while the keyboard or a card moves.
            guard lacksTypingRoom, (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            headerGivesWay = true
        }
        .onChange(of: typingHeight == nil || verticalSizeClass != .compact) { _, ended in if ended { headerGivesWay = false } }
        .fullScreenCover(item: Binding(
            get: { layout == .regular ? nil : voiceMode },
            set: { if $0 == nil, layout != .regular { closeVoiceMode() } }
        )) { voiceMode in
            VoiceModeView(model: voiceMode, style: .fullScreen, onClose: closeVoiceMode, onKeyboard: switchToKeyboard)
        }
        .onChange(of: composer?.isVoiceModePresented ?? false) { syncVoiceMode() }
        .onChange(of: isAppLocked, initial: true) { model.innerCalls?.isLocked = isAppLocked }
        .onChange(of: isAppLocked) { if isAppLocked { voiceMode?.closeForLock() } }
        .onAppear { syncVoiceMode() }
        .overlay(alignment: .top) {
            if let composer, let notice = composer.notice {
                CoderToastView(toast: notice) {
                    if composer.notice?.id == notice.id { composer.notice = nil }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: composer?.notice)
        .attachmentPresentation(attachments)
        .task {
            if runsModel { await model.run() }
        }
        .task(id: model.chat?.organizationID) { await composer?.observeModels() }
        .task(id: model.chat?.organizationID) { await composer?.observeMCPServers() }
        .task { await composer?.observeWorkspaceOptions() }
        .task(id: composer?.workspaceAsk) { await composer?.observeWorkspaceRequest() }
        .task { composer?.showInterruptedUploads() }
        .task { await composer?.observeKeyboardQueries() }
        .task(id: HardwareKeyboard.shared.isConnected) {
            if HardwareKeyboard.shared.isConnected {
                await composer?.observePromptHistory()
            }
        }
        .task(id: [model.chat?.organizationID, model.chat?.projectID]) { await composer?.observeSlashQueries() }
        .onChange(of: model.isOffline) {
            if !model.isOffline { Task { await model.retryLoad() } }
        }
        .onDisappear {
            if runsModel { composer?.endVisit() }
        }
        .onChange(of: scenePhase) { old, new in
            if old == .background, new != .background {
                Task { await model.recheckAIGatewayOnForeground() }
            }
        }
    }

    private func pinnedQuestion(_ composer: ComposerModel, noticeHeight: CGFloat) -> some View {
        let room = bottomRoom.map { $0 - noticeHeight }
        let limit = min(460, (room ?? 640) * (verticalSizeClass == .compact ? 0.72 : 0.55))
        let isShown = room.map { ComposerView.fitsCard(pinnedCardHeight, room: $0, typingHeight: typingHeight) } ?? true
        return VStack(spacing: 0) {
            if isShown {
                pinnedCard(composer, limit: limit)
                    .onGeometryChange(for: CGFloat.self) { ComposerView.settled($0.size.height) } action: { pinnedCardHeight = $0 }
            }
        }
        .padding(.horizontal, layout == .regular ? 16 : 10)
        .background(CoderColor.surfacePrimary)
    }

    @ViewBuilder
    private func pinnedCard(_ composer: ComposerModel, limit: CGFloat) -> some View {
        if let request = composer.workspaceRequest {
            WorkspaceRequestCard(composer: composer, request: request, limit: limit)
        } else if let presentation = model.shownTranscript?.pendingQuestion,
           case .question(let form) = presentation.interaction, composer.canEditAnswer(to: form) {
            AskUserQuestionCard(presentation: presentation, form: form, pinnedLimit: limit)
                .id(form.cardID)
                .environment(composer)
                .environment(\.rowStateScope, RowStateScope(store: transcriptController.rowStore, path: RowStateScope.toolPath(form.cardID)))
        }
    }

    /// Voice mode stays open until it is closed, so a chat left with voice
    /// mode open reopens it.
    private func syncVoiceMode() {
        guard let composer, composer.isVoiceModePresented else {
            voiceMode = nil
            return
        }
        // Presented while locked, as by a chat that was still being created.
        if isAppLocked {
            composer.isVoiceModePresented = false
            voiceMode = nil
            return
        }
        if voiceMode == nil {
            var context = context
            context.apply(model.displayPreferences)
            voiceMode = .live(composer: composer, conversation: model, context: context)
        }
    }

    private func closeVoiceMode() {
        composer?.isVoiceModePresented = false
    }

    private func switchToKeyboard() {
        closeVoiceMode()
        composer?.requestFocus()
    }

    @ViewBuilder
    private var content: some View {
        // One branch for the optimistic first row and the loaded
        // transcript, so the collection view and its scroll position stay.
        if let transcript = model.shownTranscript {
            transcriptView(transcript)
        } else {
            pageStateView
        }
    }

    private var offlineMissingView: some View {
        let key = UIDevice.current.userInterfaceIdiom == .pad
            ? "conversation.offline.missing.ipad" : "conversation.offline.missing"
        return loadFailedView(
            message: L10n.string(key), detail: nil,
            title: L10n.string("conversation.offline.title")
        )
    }

    @ViewBuilder
    private var pageStateView: some View {
        switch model.pageState {
        case .loading:
            if model.isOffline && model.hasLookedForCopy {
                offlineMissingView
            } else {
                ConversationSkeletonView()
                    .frame(maxWidth: layout.chatColumnWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        case .notFound:
            Text(L10n.string("conversation.notFound"))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, CoderMetrics.space24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message, let detail):
            if model.isOffline {
                offlineMissingView
            } else {
                loadFailedView(message: message, detail: detail)
            }
        case .loaded:
            EmptyView()
        }
    }

    /// `AgentChatPageErrorView` (`AgentChatPageErrorView.tsx:25-42`).
    private func loadFailedView(message: String?, detail: String?, title: String? = nil) -> some View {
        VStack(spacing: 0) {
            Text(title ?? L10n.string("conversation.loadFailed.title"))
                .font(CoderTextStyle.body.font(size: 16).weight(.medium))
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: message ?? L10n.string("conversation.loadFailed.message"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.top, CoderMetrics.space4)
            if let detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.top, CoderMetrics.space4)
            }
            Button {
                Task { await model.retry() }
            } label: {
                Label(L10n.string("conversation.tryAgain"), systemImage: "arrow.counterclockwise")
            }
            .primaryActionStyle(controlSize: .regular)
            .padding(.top, CoderMetrics.space16)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 448)
        .padding(.horizontal, CoderMetrics.space24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The archived chat's strip under the top bar
    /// (`AgentChatPageView.tsx:638-643`).
    private var archivedStrip: some View {
        Label {
            Text(L10n.string("conversation.archived"))
                .font(CoderTextStyle.body.font(size: 12))
        } icon: {
            Image(systemName: "archivebox")
                .font(.system(size: 14))
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CoderColor.surfaceSecondary, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(CoderColor.border).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func unarchiveButton(_ unarchive: ConversationUnarchive, chat: Chat) -> some View {
        Button {
            isUnarchiving = true
            Task {
                await unarchive.perform(chat)
                isUnarchiving = false
            }
        } label: {
            HStack(spacing: CoderMetrics.space8) {
                if isUnarchiving {
                    ProgressView()
                } else {
                    Image(systemName: "archivebox")
                }
                Text(L10n.string("conversation.unarchive"))
            }
            .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget)
        }
        .primaryActionStyle(controlSize: .regular)
        .disabled(isUnarchiving || model.isOffline)
        .padding(.horizontal, 12)
        .padding(.top, CoderMetrics.space8)
        .padding(.bottom, 4)
        .background(CoderColor.surfacePrimary.ignoresSafeArea(edges: .bottom))
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            titleBlock()
        }
        if let isPanelOpen, isLoaded {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isPanelOpen.wrappedValue.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .accessibilityLabel(L10n.string("conversation.togglePanel"))
                .accessibilityAddTraits(isPanelOpen.wrappedValue ? .isSelected : [])
            }
        }
        if hasActionsMenu, isLoaded {
            ToolbarItem(placement: .topBarTrailing) {
                actionsMenu
            }
        }
    }

    private var regularHeader: some View {
        HStack(spacing: CoderMetrics.space8) {
            if let isPanelOpen, showsPanelArrow {
                RoundIconButton(
                    L10n.string("conversation.closeInspector"), systemImage: "chevron.backward", badge: panelReplacement?.badge
                ) { isPanelOpen.wrappedValue = false }
                    .padding(.trailing, CoderMetrics.space4)
            }
            titleBlock(parent: openableParent)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isLoaded {
                if hasActionsMenu {
                    Menu { actionsMenuItems } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .medium))
                            .rotationEffect(.degrees(90))
                            .foregroundStyle(CoderColor.contentPrimary)
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                            .contentShape([.interaction, .hoverEffect], Circle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                        .accessibilityLabel(L10n.string("conversation.actions"))
                        .help(L10n.string("conversation.actions"))
                }
                if let isPanelOpen, !showsPanelArrow {
                    inspectorToggle(isPanelOpen)
                }
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .frame(maxWidth: layout.chatColumnWidth)
        .frame(maxWidth: .infinity)
        // Beside the controls of an iPad window.
        .containerCornerOffset(showsPanelArrow ? .leading : [], sizeToFit: true)
        .background(CoderColor.surfacePrimary, ignoresSafeAreaEdges: [])
    }

    /// The open panel has the place of the list, and the arrow leads back to it.
    private var showsPanelArrow: Bool { panelReplacement != nil && isPanelOpen?.wrappedValue == true }

    private func inspectorToggle(_ isPanelOpen: Binding<Bool>) -> some View {
        let isOn = isPanelOpen.wrappedValue
        return Button { isPanelOpen.wrappedValue.toggle() } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isOn ? CoderColor.contentInvert : CoderColor.contentPrimary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .background {
                    if isOn { Circle().fill(CoderColor.surfaceInvertPrimary) }
                }
                .overlay { Circle().strokeBorder(CoderColor.border, lineWidth: 1) }
                .contentShape([.interaction, .hoverEffect], Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel(L10n.string("conversation.toggleInspector"))
        .help(L10n.string("conversation.toggleInspector.shortcut"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// The parent link shows once the parent has loaded (`ChatTopBar.tsx:262-283`).
    private var openableParent: Chat? {
        onOpenParent == nil || !isLoaded ? nil : model.parentChat
    }

    /// The phone's parent link, a strip under the bar: the inline bar has
    /// no room for the web's breadcrumb (DECISIONS P22).
    private func parentStrip(_ parent: Chat) -> some View {
        Button { onOpenParent?(parent.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.left.up")
                    .imageScale(.small)
                Text(verbatim: parent.title)
                    .lineLimit(1, atAccessibilitySizes: 2)
                    .truncationMode(.tail)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                Spacer(minLength: 0)
            }
            .font(CoderTextStyle.meta.font(size: 13))
            .foregroundStyle(CoderColor.contentSecondary)
            .padding(.horizontal, CoderMetrics.space16)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(CoderColor.surfacePrimary, ignoresSafeAreaEdges: [])
        .accessibilityLabel(L10n.format("conversation.parentChat", parent.title))
        .accessibilityAddTraits(.isLink)
    }

    private func titleBlock(parent: Chat? = nil) -> some View {
        VStack(alignment: layout == .regular ? .leading : .center, spacing: 1) {
            HStack(spacing: 4) {
                if let parent {
                    // `max-w-[16rem]` (`ChatTopBar.tsx:268`).
                    Button { onOpenParent?(parent.id) } label: {
                        Text(verbatim: parent.title)
                            .coderTextStyle(.rowTitle, size: 15)
                            .foregroundStyle(CoderColor.contentSecondary)
                            .lineLimit(1)
                            .frame(maxWidth: 256, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(-1)
                    .accessibilityLabel(L10n.format("conversation.parentChat", parent.title))
                    .accessibilityAddTraits(.isLink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .padding(.horizontal, 2)
                        .accessibilityHidden(true)
                }
                Text(verbatim: model.chat?.title ?? "")
                    .coderTextStyle(.rowTitle, size: layout == .regular ? 16 : 17)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1, atAccessibilitySizes: layout == .regular ? 2 : 1)
                    .accessibilityAddTraits(.isHeader)
                // docs/06 section 3.6.
                if model.chat?.shared == true {
                    Image(systemName: "person.2")
                        .imageScale(.small)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityLabel(L10n.string("conversation.shared"))
                }
                if layout == .regular {
                    if let status = model.headerStatus {
                        ChatStatusGlyph(status, size: 16)
                            .help(statusText(status))
                    } else if model.wasWorking {
                        Text(L10n.string("conversation.wasWorking"))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
            if let workspaceMenu {
                workspaceMenuButton(workspaceMenu)
                    .hoverEffect(.highlight)
            } else if layout == .regular {
                if let workspaceName, !workspaceName.isEmpty { workspaceLabel(workspaceName) }
            } else if model.wasWorking || model.headerStatus != nil || workspaceName?.isEmpty == false {
                HStack(spacing: 0) {
                    if model.wasWorking {
                        wasWorkingLabel(isLast: workspaceName?.isEmpty != false)
                    } else if let status = model.headerStatus {
                        statusLabel(status, isLast: workspaceName?.isEmpty != false)
                    }
                    if let workspaceName { Text(verbatim: workspaceName) }
                }
                .font(Self.subtitleFont)
                .foregroundStyle(CoderColor.contentSecondary)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: workspaceMenu == nil && parent == nil ? .combine : .contain)
    }

    private func workspaceLabel(_ name: String, systemImage: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let systemImage { Image(systemName: systemImage) }
            Text(verbatim: name)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(-1)
            if systemImage != nil {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
        }
        .font(CoderTextStyle.meta.font(size: 12))
        .foregroundStyle(CoderColor.contentSecondary)
        .frame(minHeight: 20)
        // Reaches below the line, as the header's height holds both.
        .contentShape(Rectangle().inset(by: -8))
    }

    private func workspaceMenuButton(_ menu: ConversationWorkspaceMenu) -> some View {
        let status = layout == .regular ? nil : model.headerStatus
        return Menu {
            menu.items
            if let composer, composer.canAttachWorkspace {
                Section {
                    Button(L10n.string("conversation.detachWorkspace"), systemImage: "link.badge.minus", role: .destructive) {
                        confirmsDetach = true
                    }
                    .disabled(composer.isWorkspacePending)
                }
            }
        } label: {
            if layout == .regular {
                workspaceLabel(menu.name, systemImage: menu.systemImage)
            } else {
                // Only the name gives way when the bar is narrow; the status,
                // the icon and the chevron stay whole.
                HStack(spacing: 0) {
                    if model.wasWorking {
                        wasWorkingLabel()
                    } else if let status { statusLabel(status) }
                    Image(systemName: menu.systemImage)
                    Text(verbatim: menu.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                        .padding(.horizontal, 3)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .font(Self.subtitleFont)
                .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .accessibilityLabel(L10n.format("conversation.workspaceMenu", menu.name))
        .accessibilityValue(status.map { "\(statusText($0)), \(menu.statusLabel)" } ?? menu.statusLabel)
        .confirmationDialog(
            L10n.format("conversation.detachWorkspace.title", menu.name),
            isPresented: $confirmsDetach,
            titleVisibility: .visible
        ) {
            Button(L10n.string("conversation.detachWorkspace"), role: .destructive) {
                Task { await composer?.detachWorkspace() }
            }
        } message: {
            Text(L10n.string("conversation.detachWorkspace.message"))
        }
    }

    private var hasActionsMenu: Bool { attachments != nil || chatActions != nil }

    private var actionsMenu: some View {
        Menu {
            // A navigation bar item caps the type size, but the menu it
            // opens follows the system's, and its PR rows lay out by it.
            actionsMenuItems.environment(\.dynamicTypeSize, dynamicTypeSize)
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(L10n.string("conversation.actions"))
    }

    @ViewBuilder
    private var actionsMenuItems: some View {
        if let chatActions, let chat = model.chat {
            chatActions(chat, status)
        }
        if attachments != nil {
            Section {
                Button(L10n.string("attachment.browser.title"), systemImage: "paperclip") {
                    browser = AttachmentsBrowserModel(conversation: model)
                }
            }
        }
    }

    private var status: ChatStatus? {
        model.transcript?.chatStatus ?? model.chat?.status
    }

    /// The words of the row's badge, also for screen readers.
    private func statusText(_ status: ChatStatus) -> String {
        status == .requiresAction ? NeedsYouBadge.label : ChatStatusAppearance(status).label
    }

    private static let subtitleFont = CoderTextStyle.caption.font(size: 12)

    private func wasWorkingLabel(isLast: Bool = false) -> some View {
        HStack(spacing: 0) {
            Text(L10n.string("conversation.wasWorking"))
            if !isLast { Text(verbatim: " \u{00B7} ") }
        }
        .foregroundStyle(CoderColor.contentSecondary)
        .fixedSize()
    }

    /// The phone header's status, before the workspace. Only a status that
    /// needs a look takes its color; the spinner marks a working chat.
    private func statusLabel(_ status: ChatStatus, isLast: Bool = false) -> some View {
        let appearance = ChatStatusAppearance(status)
        return HStack(spacing: 0) {
            ChatStatusGlyph(status, size: 11)
                .accessibilityHidden(true)
                .padding(.trailing, 4)
            Text(verbatim: statusText(status))
                .foregroundStyle(status == .requiresAction ? CoderColor.warning : status == .running ? CoderColor.contentSecondary : appearance.color)
            if !isLast { Text(verbatim: " \u{00B7} ") }
        }
        .fixedSize()
    }

    // MARK: Transcript

    private func transcriptView(_ transcript: ConversationTranscript) -> some View {
        let isEmpty = transcript.rows.isEmpty && transcript.liveStatus.phase == .idle
        let offlineText: String?
        if !model.isOffline {
            offlineText = nil
        } else if let state = model.store?.state,
                  let turnStartID = state.turnStartID,
                  let firstMessageID = state.oldestStoredMessageID,
                  turnStartID < firstMessageID {
            let key = UIDevice.current.userInterfaceIdiom == .pad
                ? "conversation.older.steps.ipad" : "conversation.older.steps"
            offlineText = L10n.string(key)
        } else {
            offlineText = L10n.string("conversation.older.offline")
        }
        var context = context
        context.isStale = model.isStale
        context.waitsForClient = transcript.chatStatus == .requiresAction
        context.mcpIcons = composer?.mcpIcons ?? [:]
        context.mcpNames = composer?.mcpNames
        context.mcpSlugIcons = composer?.mcpSlugIcons ?? [:]
        context.mcpSlugs = composer?.mcpSlugs ?? [:]
        return TranscriptCollection(
            content: TranscriptContent(
                transcript: transcript,
                context: context,
                editedMessageID: composer?.editedHistoryMessageID,
                isFetchingOlder: model.isFetchingOlderMessages,
                hasFetchOlderError: model.hasFetchOlderError,
                offlineText: offlineText,
                layout: layout,
                repository: layout == .regular && showsDeploymentLinks ? model.chat?.transcriptRepository : nil
            ),
            controller: transcriptController,
            topSafeArea: topSafeArea,
            bottomSafeArea: bottomSafeArea,
            composer: composer,
            attachments: attachments,
            buildLogs: model.buildLogs,
            innerCalls: model.innerCalls,
            markdownImages: model.markdownImages,
            portForward: model.portForward,
            onNearTop: {
                if !model.isOffline { Task { await model.fetchOlderMessages() } }
            },
            onRetryOlder: {
                if !model.isOffline { Task { await model.retryOlderMessages() } }
            },
            onRetryStream: { model.retryStream() },
            onSetBlockExpanded: { model.setBlockExpanded($0, $1) }
        )
        // The rows scroll under the bars and the composer; the collection
        // view insets its content by the safe area they leave. The keyboard
        // region is ignored too: keyboard avoidance would otherwise shrink
        // the frame while the bottom inset also grows by the keyboard, and
        // the two together leave no room for rows.
        .ignoresSafeArea(edges: .vertical)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomSafeArea = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topSafeArea = $0 }
        .onChange(of: transcriptScroll) { _, request in
            if layout == .regular, let request { transcriptController.scroll(request.direction) }
        }
        // A send brings the new prompt into view from anywhere, as the web
        // does when a new turn starts.
        .onChange(of: newestUserMessageID(transcript)) { old, new in
            if let old, let new, new > old { transcriptController.scrollToEnd(animated: true) }
        }
        .onChange(of: transcript.evictedFileIDs, initial: true) { _, evicted in
            for fileID in evicted { attachments?.loader.markExpired(fileID: fileID) }
        }
        .onChange(of: transcript.chatFiles, initial: true) { _, files in
            attachments?.files = files.map { AttachmentViewerFile($0) }
        }
        .overlay {
            if isEmpty {
                Text(L10n.string("conversation.empty"))
                    .coderTextStyle(.body)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .multilineTextAlignment(.center)
                    .padding(CoderMetrics.space24)
            }
        }
        .overlay(alignment: .bottom) {
            if transcriptController.showsJumpButton {
                Button {
                    transcriptController.scrollToEnd(animated: true)
                } label: {
                    if layout == .regular {
                        Label(L10n.string("conversation.jumpToLatest"), systemImage: "arrow.down")
                            .font(CoderTextStyle.rowTitle.font(size: 14))
                            .frame(minHeight: CoderMetrics.touchTarget)
                            .padding(.horizontal, CoderMetrics.space8)
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                    }
                }
                .buttonStyle(.glass)
                .buttonBorderShape(layout == .regular ? .capsule : .circle)
                .accessibilityLabel(L10n.string(layout == .regular ? "conversation.jumpToLatest" : "conversation.scrollToBottom"))
                .padding(.bottom, CoderMetrics.space12)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: transcriptController.showsJumpButton)
    }

    private func newestUserMessageID(_ transcript: ConversationTranscript) -> Int64? {
        for row in transcript.rows.reversed() {
            if case .message(let entry, _, _) = row, entry.message.role == .user { return entry.message.id }
        }
        return nil
    }

    /// "Show in Chat" from the browser: the row holding the message, at the
    /// top of the screen, once older history holding it has paged in.
    private func scrollToMessage(_ messageID: Int64) {
        browser = nil
        let isStored = model.store?.state.messagesByID[messageID] != nil
        transcriptController.jump(pagingHistory: !isStored) { [model] in
            guard await model.loadHistory(through: messageID), let transcript = model.transcript else { return nil }
            let row = transcript.rows.first { row in
                guard case .message(let entry, _, _) = row else { return false }
                return entry.message.id == messageID || entry.mergedFrom?.contains(messageID) == true
            }
            return row.flatMap { transcript.itemID(forRow: $0.id) }
        }
    }
}
