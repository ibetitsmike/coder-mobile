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
        screenRoom.map { ($0.bottom - max($0.top, hostBarBottom ?? $0.top) - ComposerView.roomMargin) / 2 }
    }

    private var hidesNavigationBar: Bool {
        layout == .regular || (pinnedHeight > 0 && SoftwareKeyboard.shared.isShown && verticalSizeClass == .compact)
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
                if layout == .regular { regularHeader } else if let parent = openableParent { parentStrip(parent) }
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
                                heightAbove: noticeHeight + pinnedHeight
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
        .fullScreenCover(item: Binding(
            get: { layout == .regular ? nil : voiceMode },
            set: { if $0 == nil, layout != .regular { closeVoiceMode() } }
        )) { voiceMode in
            VoiceModeView(model: voiceMode, style: .fullScreen, onClose: closeVoiceMode, onKeyboard: switchToKeyboard)
        }
        .onChange(of: composer?.isVoiceModePresented ?? false) { syncVoiceMode() }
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
        VStack(spacing: 0) {
            if let presentation = model.shownTranscript?.pendingQuestion,
               case .question(let form) = presentation.interaction, composer.canEditAnswer(to: form) {
                let room = screenRoom.map { $0.bottom - max($0.top, hostBarBottom ?? $0.top) - noticeHeight } ?? 640
                let share: CGFloat = verticalSizeClass == .compact ? 0.72 : 0.55
                AskUserQuestionCard(presentation: presentation, form: form, pinnedLimit: min(460, room * share))
                    .id(form.cardID)
                    .environment(composer)
                    .environment(\.rowStateScope, RowStateScope(store: transcriptController.rowStore, path: RowStateScope.toolPath(form.cardID)))
            }
        }
        .padding(.horizontal, layout == .regular ? 16 : 10)
        .background(CoderColor.surfacePrimary)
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
            titleBlock(parent: openableParent)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isLoaded {
                if hasActionsMenu {
                    GlassCircleMenu { actionsMenuItems }
                        .accessibilityLabel(L10n.string("conversation.actions"))
                        .help(L10n.string("conversation.actions"))
                }
                if let isPanelOpen {
                    inspectorToggle(isPanelOpen)
                }
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space4)
        .frame(maxWidth: layout.chatColumnWidth)
        .frame(maxWidth: .infinity)
        .background(CoderColor.surfacePrimary, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Divider() }
    }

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
                .contentShape([.interaction, .hoverEffect], Circle())
                .glassEffect(isOn ? .identity : .regular.interactive(), in: Circle())
        }
        .buttonStyle(.plain)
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
        let inline = layout == .regular && !dynamicTypeSize.isAccessibilitySize
        let stack = inline
            ? AnyLayout(HStackLayout(spacing: CoderMetrics.space12))
            : AnyLayout(VStackLayout(alignment: layout == .regular ? .leading : .center, spacing: 1))
        return stack {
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
                    if let status = headerStatus {
                        ChatStatusGlyph(status, size: 16)
                            .help(ChatStatusAppearance(status).label)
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
            } else if model.wasWorking || headerStatus != nil || workspaceName?.isEmpty == false {
                HStack(spacing: 0) {
                    if model.wasWorking {
                        wasWorkingLabel(isLast: workspaceName?.isEmpty != false)
                    } else if let status = headerStatus {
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
        .frame(minHeight: CoderMetrics.touchTarget)
        .contentShape(Rectangle())
    }

    private func workspaceMenuButton(_ menu: ConversationWorkspaceMenu) -> some View {
        let status = layout == .regular ? nil : headerStatus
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
        .accessibilityValue(status.map { "\(ChatStatusAppearance($0).label), \(menu.statusLabel)" } ?? menu.statusLabel)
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

    private var headerStatus: ChatStatus? {
        guard !model.wasWorking, let status else { return nil }
        switch status {
        case .waiting, .unknown: return nil
        default: return status
        }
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
            Text(verbatim: appearance.label)
                .foregroundStyle(status == .running ? CoderColor.contentSecondary : appearance.color)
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
        context.mcpIcons = composer?.mcpIcons ?? [:]
        context.mcpSlugIcons = composer?.mcpSlugIcons ?? [:]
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
        .onChange(of: transcript.chatImages, initial: true) { _, images in
            attachments?.chatImages = images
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

/// One timeline row, or the part of one a working block splits off: a user
/// bubble, an assistant message, a system notice, or the live assistant row.
struct TimelineRowView: View {
    let row: TimelineRow
    /// The row's pieces this view renders, or nil for the whole row.
    var pieceRange: PieceRange?
    var inWorkingBlock = false
    let transcript: TranscriptRef
    let context: ToolPresentationContext
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        Group {
            switch row {
            case .message(let entry, _, _):
                switch entry.message.role {
                case .user:
                    UserBubble(entry: entry, neighbors: transcript.userNeighbors[row.id], turnEndedAt: transcript.turnTimes.byPrompt[row.id])
                case .system:
                    SystemNotice(title: nil, text: entry.parsed.markdown)
                default:
                    assistant(entry)
                }
            case .live:
                LiveAssistantRow(pieceRange: pieceRange, transcript: transcript, context: context)
            }
        }
        .environment(\.markdownImageScope, imageScope)
    }

    /// The streaming row has no message ID yet, so a Load there does not
    /// carry over to the message it becomes.
    private var imageScope: String {
        if case .message(let entry, _, _) = row { return String(entry.message.id) }
        return "live"
    }

    @ViewBuilder
    private func assistant(_ entry: ParsedMessageEntry) -> some View {
        let content = sliceContent(
            blocks: entry.parsed.blocks, tools: entry.parsed.tools, pieceRange: pieceRange,
            hideAttachments: !inWorkingBlock && !transcript.inlineAttachmentRows.contains(row.id)
        )
        let items = Group {
            BlockList(
                blocks: content.blocks,
                tools: content.tools,
                context: context,
                sourceIndices: content.sourceIndices,
                thinkingDurations: thinkingDurations(entry),
                turnEndedAt: transcript.turnTimes.byRow[row.id]
            )
            // The pill and notices follow the whole message, so only the
            // slice that ends the row shows them.
            if content.endsRow {
                ForEach(entry.parsed.hookNotices, id: \.self) { notice in
                    SystemNotice(title: L10n.string("system.hookNotice"), text: notice)
                        .containerValue(\.stepKind, .text)
                }
                if !inWorkingBlock {
                    TurnPills(
                        copyText: answerCopyText(entry.parsed),
                        attachments: transcript.turnAttachments[row.id],
                        sources: transcript.turnSources[row.id] ?? [],
                        completedAt: transcript.turnTimes.shown(under: row.id),
                        evictedFileIDs: transcript.evictedFileIDs
                    )
                }
            }
        }
        if insideReceipt {
            items
        } else {
            VStack(alignment: .leading, spacing: 12) {
                items
            }
        }
    }

    /// Reasoning parts record when they started and finished; a thinking
    /// block lasts from its first part's start to its last part's end.
    private func thinkingDurations(_ entry: ParsedMessageEntry) -> [Int: TimeInterval] {
        guard let parts = entry.message.content else { return [:] }
        var spans: [Int: (start: Date, end: Date)] = [:]
        for (index, part) in parts.enumerated() {
            guard case .reasoning(let reasoning) = part,
                  index < entry.parsed.partBlockIndices.count,
                  let start = reasoning.createdAt?.date,
                  let end = reasoning.completedAt?.date
            else { continue }
            let block = entry.parsed.partBlockIndices[index]
            let current = spans[block]
            spans[block] = (min(current?.start ?? start, start), max(current?.end ?? end, end))
        }
        return spans.mapValues { $0.end.timeIntervalSince($0.start) }
    }
}

/// The live assistant row (`AssistantOutput.tsx`): stream blocks, the
/// retry or reconnect callout, and the generic activity indicator.
struct LiveAssistantRow: View {
    var pieceRange: PieceRange?
    let transcript: TranscriptRef
    let context: ToolPresentationContext
    @Environment(\.insideReceipt) private var insideReceipt

    var body: some View {
        let content = sliceContent(
            blocks: transcript.liveBlocks, tools: transcript.liveTools, pieceRange: pieceRange,
            hideAttachments: false
        )
        let blocks = content.blocks
        let tools = content.tools
        let items = Group {
            if !blocks.isEmpty {
                BlockList(
                    blocks: blocks,
                    tools: tools,
                    context: context,
                    isLive: true,
                    sourceIndices: content.sourceIndices,
                    workingCommandToolID: workingCommandToolID(blocks: blocks, tools: tools)
                )
            }
            // The live status trails the stream, so only the slice that
            // ends the row shows it.
            if content.endsRow {
                switch transcript.liveStatus.phase {
                case .retrying(let retry):
                    StatusCallout(content: .retry(retry))
                        .containerValue(\.stepKind, .text)
                case .reconnecting(let schedule):
                    StatusCallout(content: .reconnect(schedule))
                        .containerValue(\.stepKind, .text)
                default:
                    EmptyView()
                }
                if transcript.liveStatus.phase == .interrupting || showsGenericThinking(phase: transcript.liveStatus.phase, blocks: blocks, tools: tools) {
                    LiveActivitySlot(interrupting: transcript.liveStatus.phase == .interrupting)
                }
            }
        }
        if insideReceipt {
            items
        } else {
            VStack(alignment: .leading, spacing: 12) {
                items
            }
            .frame(minHeight: 24, alignment: .top)
        }
    }

    /// A running foreground command at the end of the stream renders as the
    /// working row (design screen 10).
    private func workingCommandToolID(blocks: [RenderBlock], tools: [MergedTool]) -> String? {
        guard let id = blocks.last?.toolID,
              let tool = tools.first(where: { $0.id == id }),
              tool.isShellCall, tool.status == .running
        else { return nil }
        let data = ExecuteRenderData(tool)
        guard !data.isBackgrounded, data.blocks.isEmpty, !data.command.isEmpty else { return nil }
        return id
    }
}

