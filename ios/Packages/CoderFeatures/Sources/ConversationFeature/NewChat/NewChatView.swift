import CoderModels
import DesignKit
import SwiftUI

public struct NewChatView: View {
    let model: NewChatModel
    let onClose: (() -> Void)?
    let onCreated: (Chat) -> Void

    public init(model: NewChatModel, onClose: @escaping () -> Void, onCreated: @escaping (Chat) -> Void) {
        self.model = model
        self.onClose = onClose
        self.onCreated = onCreated
    }

    public init(inline model: NewChatModel, onCreated: @escaping (Chat) -> Void) {
        self.model = model
        self.onClose = nil
        self.onCreated = onCreated
    }

    public var body: some View {
        NewChatPage(model: model, onClose: onClose, onCreated: onCreated)
    }
}

extension NewChatModel {
    /// The page takes files, and no debug prefill will replace the text.
    public var canTakeShare: Bool { !isInputDisabled && debugPrefill != .loading }

    /// Adds what another app shared to the draft: text on a new line, files
    /// as attachments.
    public func addShared(text shared: String, files: [URL]) {
        addShared(text: shared)
        for url in files {
            guard let file = try? ComposerIncomingFile(contentsOf: url) else { continue }
            if isChatAttachmentMediaType(file.mediaType) || uploadsAsJPEG(file.mediaType) {
                file.hand(to: newChatAttachHandler(self))
            } else {
                // The other app's file is gone after this, so it waits here
                // for the user to pick a workspace.
                let data = file.data
                queueWorkspaceFile(
                    name: sanitizeChatFileName(file.name), mediaType: file.mediaType, size: data.count, keepsWithoutWorkspace: true
                ) { _ in AttachmentBytes(data: data) }
            }
        }
    }
}

@MainActor
private func newChatAttachHandler(_ model: NewChatModel) -> AttachHandler {
    AttachHandler(
        attach: { name, mediaType, size, preview, text, load in
            model.attach(name: name, mediaType: mediaType, size: size, previewData: preview, textContent: text, load: load)
        },
        attachPreparing: { name, mediaType, prepare in
            model.attach(name: name, mediaType: mediaType, preparing: prepare)
        }
    )
}

private struct NewChatPage: View {
    @Bindable var model: NewChatModel
    let onClose: (() -> Void)?
    let onCreated: (Chat) -> Void
    @State private var isPromptFocused = false
    @State private var showsFiles = false
    @State private var showsPhotos = false
    @State private var showsCamera = false
    @State private var selection: Range<Int>?
    @State private var scrolledToCaution = false
    @State private var showsWorkspacePicker = false
    @State private var mcpManageTarget: MCPManageTarget?
    @Environment(\.mcpConnectionsPage) private var mcpConnectionsPage
    @State private var screenRoom: ScreenRoom?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.remoteIcons) private var icons

    private var isInline: Bool { onClose == nil }

    var body: some View {
        Group {
            if let onClose {
                cover(onClose: onClose)
            } else {
                inlineForm
            }
        }
        .sheet(isPresented: $showsWorkspacePicker, onDismiss: { isPromptFocused = true }) {
            NewChatWorkspacePicker(model: model)
        }
        .mcpConnectionsSheet($mcpManageTarget, page: mcpConnectionsPage)
        .attachmentPickers(showsFiles: $showsFiles, showsPhotos: $showsPhotos, showsCamera: $showsCamera, attach: attachHandler)
        .task { await model.load() }
        .task { model.showInterruptedUploads() }
        .task { await model.loadDebugPrefill() }
        .task { await model.setup.observe() }
        .task(id: model.effectiveOrganization?.id) { await model.loadOrganization() }
        .task(id: [model.organizationID, model.skillProjectID]) { await model.observeSlashQueries() }
        .onChange(of: [model.organizationID, model.skillProjectID], initial: true) { model.reconcileSkillChipScope() }
        // At accessibility sizes the keyboard would scroll a link's caution away.
        .onAppear { if !isInline, !(dynamicTypeSize.isAccessibilitySize && model.linkPrompt != nil) { isPromptFocused = true } }
        .onChange(of: model.focusRequest) { isPromptFocused = true }
        .modifier(ProjectActionsForegroundRefetch(host: model))
        .alert(
            L10n.string("newChat.organization.change.title"),
            isPresented: Binding(
                get: { model.pendingOrganizationChange != nil },
                set: { if !$0 { model.pendingOrganizationChange = nil } }
            )
        ) {
            Button(L10n.string("newChat.organization.change.cancel"), role: .cancel) { model.pendingOrganizationChange = nil }
            Button(L10n.string("newChat.organization.change.continue")) { model.confirmOrganizationChange() }
        } message: {
            Text(L10n.string("newChat.organization.change.message"))
        }
    }

    private func cover(onClose: @escaping () -> Void) -> some View {
        NavigationStack {
            Group {
                if model.debugPrefill == .loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(CoderColor.surfacePrimary.ignoresSafeArea())
                        .accessibilityLabel(L10n.string("newChat.debugBuild.loading"))
                } else {
                    form
                }
            }
            .navigationTitle(L10n.string("newChat.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(L10n.string("newChat.close"))
                }
            }
        }
    }

    private var inlineForm: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            alerts
            if model.showsOrganizationPicker || model.showsProjectPicker { runsInBar }
            ProjectSkillActions(actions: model.projectActions, onInvoke: model.invokeProjectAction)
            VStack(alignment: .leading, spacing: 0) {
                if !model.attachments.isEmpty || !model.chips.isEmpty {
                    chips.padding(.horizontal, 16).padding(.bottom, 10)
                }
                promptEditor.padding(.horizontal, 16)
                bottomBar
                    .slashMenu(model.slashMenu, horizontalPadding: 12, onSelect: model.selectSlashItem)
            }
            .padding(.top, 16)
            .padding(.bottom, 8)
            .composerSurface(shape: shape, isFocused: isPromptFocused, isDropTarget: model.isFileDropTargeted)
            .composerDropDestination(isEnabled: !model.isInputDisabled, isTargeted: $model.isFileDropTargeted, attach: attachHandler)
        }
        .overlay(alignment: .top) {
            if let notice = model.notice {
                CoderToastView(toast: notice) { model.notice = nil }
            }
        }
    }

    private var form: some View {
        ScrollViewReader { proxy in
            formScroll
                .onAppear {
                    // Once per page: returning from a picker must not move it.
                    guard !scrolledToCaution, model.linkPromptWarning != nil else { return }
                    scrolledToCaution = true
                    // Smaller sizes scroll only if it is out of view.
                    proxy.scrollTo(Self.cautionAnchor, anchor: dynamicTypeSize.isAccessibilitySize ? .top : nil)
                }
        }
    }

    private static let cautionAnchor = "prompt-link-caution"

    private var formScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !pinsRunsIn { runsInBar }
                alerts
                ProjectSkillActions(actions: model.projectActions, onInvoke: model.invokeProjectAction)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                if let warning = model.linkPromptWarning {
                    PromptLinkWarning(text: warning, onDiscard: model.discardLinkPrompt)
                        .disabled(model.isSubmitting)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 4)
                        .id(Self.cautionAnchor)
                }
                prompt
                // At accessibility sizes the setup notice follows the
                // prompt too: in the bottom bar the bar scrolled its first
                // lines under the prompt card.
                if dynamicTypeSize.isAccessibilitySize, let notice = model.setupNotice {
                    AgentSetupNoticeView(notice: notice, setup: model.setup, organizationName: model.effectiveOrganization?.name)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }
                // At accessibility sizes the card in the bottom bar would
                // cover the caution and the prompt, so it follows the editor
                // as in the web's composer (`AgentChatInput.tsx:1125-1145`).
                // Smaller, the bar keeps it in view above the keyboard.
                if dynamicTypeSize.isAccessibilitySize, let notice = model.hiddenCharactersNotice {
                    InvisibleUnicodeWarning(text: notice)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 12)
                }
            }
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        // At accessibility sizes the soft edge left the large prompt text
        // legible under the title and the close button.
        .scrollEdgeEffectStyle(dynamicTypeSize.isAccessibilitySize ? .hard : nil, for: .top)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .safeAreaBar(edge: .top, spacing: 0) {
            if pinsRunsIn { runsInBar }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
                // Too tall for the room, as in landscape with the keyboard
                // up, the bar scrolls and leaves the prompt half the room.
                .scrollsPast(screenRoom.map { ($0.bottom - $0.top - ComposerView.roomMargin) / 2 }, keepingInView: Self.controlsID)
                .background(CoderColor.surfacePrimary.ignoresSafeArea(edges: .bottom))
                .background { ScreenRoomProbe { screenRoom = $0 } }
                // Above the bar like the conversation's menu, over the
                // prompt's empty space.
                .slashMenu(model.slashMenu, horizontalPadding: 12, onSelect: model.selectSlashItem)
        }
        .overlay(alignment: .top) {
            if let notice = model.notice {
                CoderToastView(toast: notice) { model.notice = nil }
                    .padding(.top, 8)
            }
        }
    }

    // MARK: Alerts

    @ViewBuilder
    private var alerts: some View {
        let messages = model.isOffline ? [] : [model.workspacesError, model.mcpServersError, model.permissionsError, model.modelsError, model.overridesError].compactMap { $0 }
        let debugAlert = debugBuildAlert
        if debugAlert != nil || model.denial != nil || model.createError != nil || !messages.isEmpty {
            VStack(spacing: 8) {
                // `DebugWorkspaceBuildAlert` sits above the form (`AgentCreatePage.tsx:63-93`).
                if let debugAlert {
                    NewChatAlert(title: debugAlert.title, message: debugAlert.message, detail: nil, isInfo: debugAlert.isInfo)
                }
                // The denial replaces the create error (`AgentCreateForm.tsx:940-951`).
                if let denial = model.denial {
                    ChatAccessDeniedAlert(message: denial.message, isRefreshing: model.isRefreshingAccess) {
                        Task { await model.refreshAccess() }
                    }
                } else if let error = model.createError {
                    NewChatAlert(
                        title: error.kind == .hookDispatchFailed ? L10n.string("conversation.errorTitle.hookDispatchFailed") : nil,
                        message: error.message,
                        detail: error.detail,
                        isInfo: error.kind == .hookDenied
                    )
                }
                ForEach(messages, id: \.self) { message in
                    NewChatAlert(title: nil, message: message, detail: nil, isInfo: false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private var debugBuildAlert: (title: String, message: String, isInfo: Bool)? {
        switch model.debugPrefill {
        case .loadFailed(let message):
            (L10n.string("newChat.debugBuild.loadFailed.title"), message, false)
        case .notFailed(let build):
            (
                L10n.string("newChat.debugBuild.notFailed.title"),
                L10n.format(
                    "newChat.debugBuild.notFailed.message",
                    build.buildNumber,
                    build.workspaceOwnerName,
                    build.workspaceName,
                    build.job.status.rawValue
                ),
                true
            )
        case .loading, .ready, nil:
            nil
        }
    }

    // MARK: Runs in

    /// Out of the scroll view, so that revealing the caret never scrolls the
    /// project out of reach. In landscape on a phone the keyboard leaves too
    /// little room for the prompt beneath it.
    private var pinsRunsIn: Bool { verticalSizeClass != .compact }

    /// Keep the destination visible even when only one organization permits chat creation.
    private var runsInBar: some View {
        HStack(spacing: CoderMetrics.space8) {
            if model.showsOrganizationPicker, let organization = model.effectiveOrganization {
                organizationMenu(organization)
            }
            if model.denial != .product {
                projectMenu
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, isInline ? 0 : 16)
        .padding(.vertical, 4)
        .background(CoderColor.surfacePrimary, ignoresSafeAreaEdges: [])
    }

    /// `CompactProjectSelector.tsx:74-196`, without its "New project" row.
    private var projectMenu: some View {
        let selected = model.selectedProject
        let name = selected?.name ?? L10n.string("newChat.project.none")
        return Menu {
            Section {
                projectToggle(nil) {
                    // The web marks "No project" with a chat bubble
                    // (`CompactProjectSelector.tsx:128`).
                    Label(L10n.string("newChat.project.none"), systemImage: "message")
                }
            }
            Section {
                if model.isProjectsLoading {
                    Text(L10n.string("newChat.project.loading"))
                } else if let error = model.projectsError {
                    Text(verbatim: error)
                    Button(L10n.string("newChat.project.retry")) { Task { await model.retryProjects() } }
                } else {
                    ForEach(model.projectOptions, id: \.id) { project in
                        projectToggle(project) {
                            Label {
                                Text(verbatim: project.name)
                            } icon: {
                                MenuImage.tile(name: project.name, image: icons?.image(for: project.icon), colorScheme: colorScheme, scale: displayScale)
                            }
                        }
                    }
                }
            }
        } label: {
            runsInCapsule {
                if let selected {
                    ProjectIcon(name: selected.name, icon: selected.icon, size: Self.capsuleTileSize)
                } else {
                    Image(systemName: "folder")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                capsuleText(name)
            }
        }
        .disabled(!model.showsProjectPicker || model.isSubmitting || model.isOffline)
        .accessibilityLabel(L10n.format("newChat.project.a11y", name))
        .task(id: model.projectOptions.map(\.icon)) {
            for project in model.projectOptions { icons?.load(project.icon) }
        }
    }

    /// A row with the system checkmark on the selected project.
    private func projectToggle(_ project: ChatProject?, @ViewBuilder label: () -> some View) -> some View {
        Toggle(isOn: Binding(
            get: { model.selectedProject?.id == project?.id },
            set: { _ in model.selectProject(project) }
        ), label: label)
    }

    /// `CompactOrgSelector`.
    private func organizationMenu(_ selected: Organization) -> some View {
        Menu {
            ForEach(model.permittedOrganizations, id: \.id) { organization in
                Toggle(isOn: Binding(
                    get: { organization.id == model.effectiveOrganization?.id },
                    set: { _ in model.requestOrganization(organization) }
                )) {
                    Label {
                        Text(verbatim: Self.name(organization))
                    } icon: {
                        MenuImage.tile(
                            name: Self.name(organization), image: icons?.image(for: organization.icon),
                            colorScheme: colorScheme, scale: displayScale
                        )
                    }
                }
            }
        } label: {
            runsInCapsule {
                ProjectIcon(name: Self.name(selected), icon: selected.icon, size: Self.capsuleTileSize)
                capsuleText(Self.name(selected))
            }
        }
        .disabled(model.isSubmitting || model.isOffline)
        .accessibilityLabel(L10n.format("newChat.organization.a11y", Self.name(selected)))
        .task(id: model.permittedOrganizations.map(\.icon)) {
            for organization in model.permittedOrganizations { icons?.load(organization.icon) }
        }
    }

    private static func name(_ organization: Organization) -> String {
        organization.displayName.isEmpty ? organization.name : organization.displayName
    }

    private static let capsuleTileSize: CGFloat = 22

    private func capsuleText(_ text: String) -> some View {
        Text(verbatim: text)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
            .lineLimit(1)
    }

    private func runsInCapsule(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: CoderMetrics.space8) {
            content()
            Image(systemName: "chevron.down")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(CoderColor.contentSecondary)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(minHeight: CoderMetrics.touchTarget)
        .background(Capsule().fill(CoderColor.surfaceSecondary))
        .overlay(Capsule().strokeBorder(CoderColor.border))
        .contentShape(Capsule())
    }

    // MARK: Prompt

    /// The open chat's composer card (`ComposerView.card`), with the chips
    /// above the text as there and in the web's `AgentChatInput`.
    private var prompt: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            if !model.attachments.isEmpty || !model.chips.isEmpty {
                chips
            }
            promptEditor
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 10))
        .composerSurface(shape: shape, isFocused: isPromptFocused, isDropTarget: model.isFileDropTargeted)
        .padding(.horizontal, 16)
        .composerDropDestination(isEnabled: !model.isInputDisabled, isTargeted: $model.isFileDropTargeted, attach: attachHandler)
    }

    private var chips: some View {
        ComposerChipRow {
            ForEach(Array(model.chips.enumerated()), id: \.offset) { index, chip in
                if case .skill(let source, let name) = chip {
                    SkillChip(source: source, name: name) { model.removeChip(at: index) }
                }
            }
            ForEach(model.attachments) { attachment in
                AttachmentChip(
                    attachment: attachment,
                    onRemove: { model.removeAttachment(attachment.id) },
                    onRetry: model.canRetryAttachment(attachment) ? { model.retryAttachment(attachment.id) } : nil,
                    onStartWorkspace: { model.startWorkspace() },
                    isStartDisabled: model.isOffline
                ) {
                    await model.pasteInline(attachment.id, loading: $0) { selection }
                }
            }
        }
    }

    private var placeholder: String { isInline ? L10n.string("newChat.inline.placeholder") : L10n.string("newChat.placeholder") }

    private var promptEditor: some View {
        ZStack(alignment: .topLeading) {
            if model.text.isEmpty {
                Text(placeholder)
                    .font(CoderTextStyle.body.font(size: 18))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            ComposerTextView(
                text: $model.text,
                selection: $selection,
                caretRequest: model.caretRequest,
                undoableEdit: model.undoableEdit,
                onUndoChips: { model.chips = $0 },
                isFocused: $isPromptFocused,
                placeholder: placeholder,
                isDisabled: model.isTextDisabled,
                accessibilityLabel: L10n.string("newChat.prompt"),
                accessibilityHint: model.linkPromptWarning ?? "",
                fontSize: 18,
                maximumLines: isInline ? 8 : nil,
                minimumHeight: isInline ? 90 : 160,
                revealsCaretInEnclosingScrollView: true,
                paste: ComposerPasteTarget(
                    allowsAttachments: !model.isInputDisabled,
                    acceptsFile: model.acceptsAttachment(mediaType:),
                    attach: attachHandler
                ),
                sendShortcut: model.sendShortcut,
                onKey: { key, modifiers, _ in
                    if let handled = model.handleSlashMenuKey(key) { return handled }
                    return key == .returnKey && model.handleReturnKey(modifiers, onCreated: onCreated)
                }
            )
                .modifier(SlashTriggerTracking(model: model, selection: selection))
                .onChange(of: isPromptFocused) {
                    if !isPromptFocused { model.dismissSlashMenu() }
                }
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isInline || !dynamicTypeSize.isAccessibilitySize, let notice = model.setupNotice {
                AgentSetupNoticeView(notice: notice, setup: model.setup, organizationName: model.effectiveOrganization?.name)
                    .padding(.horizontal, 16)
            }
            if isInline || !dynamicTypeSize.isAccessibilitySize, let notice = model.hiddenCharactersNotice {
                InvisibleUnicodeWarning(text: notice)
                    .padding(.horizontal, 16)
            }
            if let error = model.dictation.error, !model.dictation.isRecording {
                DictationErrorView(error: error)
                    .padding(.horizontal, 16)
            }
            let mcpMenu = ComposerMCPMenu(model: model, manageTarget: mcpConnectionsPage == nil ? nil : $mcpManageTarget)
            ComposerRowLayout(isOneRow: false, controlsOutset: 0, wrapsTrailing: true) {
                ComposerPlusMenu(mcp: mcpMenu) { plusActions }
                    .layoutValue(key: ComposerSlot.self, value: .leading)
                if model.isPlanFirst {
                    PlanFirstChip(isPending: model.isSubmitting || model.isOffline) { model.isPlanFirst = false }
                        .layoutValue(key: ComposerSlot.self, value: .leading)
                }
                ComposerModelChip(
                    options: model.modelOptions,
                    recentIDs: model.recentModelIDs,
                    selectedID: model.selectedModelID,
                    reasoningEffort: model.reasoningEffort,
                    placeholder: model.modelPlaceholder,
                    isLoading: !model.isOrganizationSettled || model.isModelCatalogLoading,
                    isDisabled: model.isInputDisabled,
                    onSelect: model.selectModel,
                    onSelectEffort: model.selectReasoningEffort,
                    isOffline: model.isOffline,
                    // The keyboard also limits height on wide screens like
                    // an unfolded Duo.
                    accessibilityNameLines: 1
                )
                .layoutValue(key: ComposerSlot.self, value: .leading)
                .layoutValue(key: ComposerWraps.self, value: true)
                if let workspace = model.selectedWorkspace {
                    workspaceChip(workspace)
                        .layoutValue(key: ComposerSlot.self, value: .leading)
                        .layoutValue(key: ComposerWraps.self, value: true)
                }
                if let mcpMenu {
                    mcpMenu.chip
                        .layoutValue(key: ComposerSlot.self, value: .leading)
                }
                if model.dictation.isRecording {
                    DictationLevelView(dictation: model.dictation)
                        .layoutValue(key: ComposerSlot.self, value: .trailing)
                }
                if model.dictation.isSupported {
                    DictationButton(
                        dictation: model.dictation,
                        isDisabled: model.isInputDisabled,
                        start: model.startDictation,
                        accept: model.acceptDictation,
                        cancel: model.cancelDictation
                    )
                    .layoutValue(key: ComposerSlot.self, value: .trailing)
                }
                Group {
                    if model.dictation.isRecording {
                        DictationAcceptButton(accept: model.acceptDictation)
                    } else {
                        sendButton
                    }
                }
                .layoutValue(key: ComposerSlot.self, value: .trailing)
            }
            .padding(.horizontal, 10)
            .id(Self.controlsID)
            .task { await model.dictation.checkSupport() }
            if model.isOffline {
                Text(L10n.string("composer.offline"))
                    .font(CoderTextStyle.body.font(size: 12))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            if model.showsAPIKeysHelp {
                APIKeysHelpLine()
                    .padding(.horizontal, 16)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private static let controlsID = "new-chat-controls"

    private var isWorkspacePickerDisabled: Bool {
        model.isWorkspacesLoading || !model.isOrganizationSettled || model.isSubmitting || model.isOffline
    }

    /// The web's workspace badge (`ChatToolBadges.tsx:102`), a menu here
    /// as its remove button would be too small to tap.
    private func workspaceChip(_ workspace: Workspace) -> some View {
        Menu {
            Button(L10n.string("newChat.workspace.change"), systemImage: "arrow.left.arrow.right") { showsWorkspacePicker = true }
                .disabled(isWorkspacePickerDisabled)
            Button(L10n.string("newChat.workspace.remove"), systemImage: "xmark", role: .destructive) { model.toggleWorkspace(workspace) }
                .disabled(model.isSubmitting || model.isOffline)
        } label: {
            Label(workspace.name, systemImage: "desktopcomputer")
                .labelStyle(ChipLabelStyle())
                .composerChip()
                .lineLimit(1)
        }
        .accessibilityLabel(L10n.format("newChat.workspace.a11y", workspace.name))
    }

    private var attachHandler: AttachHandler { newChatAttachHandler(model) }

    @ViewBuilder private var plusActions: some View {
        ComposerAttachmentActions(showsFiles: $showsFiles, showsPhotos: $showsPhotos, showsCamera: $showsCamera)
            .disabled(model.isInputDisabled)
        Toggle(isOn: $model.isPlanFirst) {
            Label(L10n.string("composer.planFirst"), systemImage: "list.bullet.clipboard")
        }
        .disabled(model.isSubmitting || model.isOffline)
        Button(L10n.string("composer.attachWorkspace"), systemImage: "desktopcomputer") { showsWorkspacePicker = true }
            .disabled(isWorkspacePickerDisabled)
    }

    private var sendButton: some View {
        Button {
            if model.hasActiveUploads {
                model.notice = CoderToast(style: .warning, text: L10n.string("composer.waitForUploads"))
                return
            }
            model.submit(onCreated: onCreated)
        } label: {
            Group {
                if model.isSubmitting {
                    ProgressView().tint(CoderColor.contentInvert).composerRoundButton(prominent: true)
                } else {
                    Image(systemName: "arrow.up").composerRoundButton(prominent: true)
                }
            }
            .opacity(model.canSend || model.isSubmitting ? 1 : 0.32)
        }
        .buttonStyle(.plain)
        .disabled(model.isOffline || (!model.canSend && !model.hasActiveUploads))
        .accessibilityLabel(L10n.string("composer.send"))
    }
}

private struct NewChatAlert: View {
    let title: String?
    let message: String
    let detail: String?
    let isInfo: Bool

    var body: some View {
        // At accessibility sizes the icon goes above the text, which beside
        // it ran a narrow column through the short room above the bar.
        CardIconStack(alignment: .top, spacing: 8) {
            Image(systemName: isInfo ? "info.circle" : "exclamationmark.triangle")
                .foregroundStyle(isInfo ? CoderColor.contentLink : CoderColor.destructive)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                if let title {
                    Text(verbatim: title).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.contentPrimary)
                }
                Text(verbatim: message).coderTextStyle(.callout).foregroundStyle(CoderColor.contentPrimary)
                if let detail {
                    Text(verbatim: detail).coderTextStyle(.caption).foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).strokeBorder(isInfo ? CoderColor.border : CoderColor.destructive.opacity(0.5)))
        .accessibilityElement(children: .combine)
    }
}

/// `ChatAccessDeniedAlert` (`AP/components/ChatAccessDeniedAlert.tsx:10-32`):
/// an info alert with a docs link and a Refresh button.
private struct ChatAccessDeniedAlert: View {
    let message: String
    let isRefreshing: Bool
    let refresh: () -> Void

    var body: some View {
        CardIconStack {
            Image(systemName: "info.circle")
                .foregroundStyle(CoderColor.contentLink)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("newChat.denied.title"))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(description)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .tint(CoderColor.contentLink)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: refresh) {
                    HStack(spacing: 6) {
                        if isRefreshing { ProgressView().controlSize(.small).tint(CoderColor.contentInvert) }
                        Text(L10n.string("newChat.denied.refresh"))
                    }
                }
                .primaryActionStyle(controlSize: .regular)
                .disabled(isRefreshing)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).strokeBorder(CoderColor.border))
    }

    private var description: AttributedString {
        var text = AttributedString(message + " ")
        let link = L10n.format("newChat.denied.docs", Self.docsURL)
        text += (try? AttributedString(markdown: link)) ?? AttributedString(link)
        return text
    }

    /// The web links `docs("/coder-agents/getting-started#control-who-can-use-coder-agents")`,
    /// a 404 on the published docs; the page lives under `ai-coder/agents`.
    private static let docsURL = "https://coder.com/docs/ai-coder/agents/getting-started#control-who-can-use-coder-agents"
}

private struct NewChatWorkspacePicker: View {
    @Bindable var model: NewChatModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.newWorkspaceFlow) private var newWorkspace
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            WorkspacePickerList(
                workspaces: model.pickerWorkspaces,
                selectedID: model.selectedWorkspaceID,
                isSelectable: model.isWorkspaceSelectable,
                footer: L10n.string("newChat.workspace.footer"),
                onCreate: newWorkspace?.isAvailable(model.newWorkspaceOrganizationID) == true ? { isCreating = true } : nil
            ) { workspace in
                model.toggleWorkspace(workspace)
                dismiss()
            }
            .navigationTitle(L10n.string("composer.attachWorkspace"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("attachment.done")) { dismiss() }
                }
            }
            .task { await newWorkspace?.prepare() }
            .sheet(isPresented: $isCreating) {
                // The draft stays, with the new workspace attached to it.
                newWorkspace?.content(model.newWorkspaceOrganizationID) { workspace in
                    Task {
                        await model.attachCreatedWorkspace(workspace)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// The prompt link's caution (`AgentChatInput.tsx:1044-1051`).
private struct PromptLinkWarning: View {
    let text: String
    let onDiscard: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("newChat.promptLink.title")).fontWeight(.semibold)
                    Text(verbatim: text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(CoderColor.warning)
            .accessibilityElement(children: .combine)
            Button(L10n.string("newChat.promptLink.discard"), action: onDiscard)
                .foregroundStyle(CoderColor.contentLink)
                .frame(minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .coderTextStyle(.caption)
    }
}
