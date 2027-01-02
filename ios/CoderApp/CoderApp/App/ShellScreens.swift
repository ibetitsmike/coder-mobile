import AgentsFeature
import AutomationsFeature
import CoderModels
import ConversationFeature
import DesignKit
import PanelFeature
import ProjectsFeature
import SwiftUI
import WorkspacesFeature

/// One open conversation over models the shell keeps across layouts.
struct ChatScreen: View {
    private struct AutomationLoadKey: Equatable {
        let chatID: String
        let organizationID: String?
        let automationID: String?
        let isOffline: Bool
        let isOffered: Bool
    }

    let session: SignedInSession
    let models: ChatScreenModels
    let attachments: AttachmentLoader
    let actions: ChatActionsModel
    let onOpenChat: (String) -> Void
    let onOpenAutomation: (AutomationRef) -> Void
    let onOpenProject: (String) -> Void
    let onOpenParent: (String) -> Void
    let onViewWorkspace: (Workspace) -> Void

    var body: some View {
        @Bindable var models = models
        ConversationWithPanel(
            panel: models.panel,
            bridge: models.bridge,
            showsSheet: $models.showsPanelSheet,
            runsWatchers: false,
            isLoaded: models.conversation.pageState == .loaded,
            attachments: models.panelAttachments,
            overview: models.overview,
            automations: automations,
            project: project,
            onOpenChat: onOpenChat,
            onViewWorkspace: onViewWorkspace
        ) { isPanelOpen in
            ConversationView(
                model: models.conversation,
                composer: models.composer,
                attachments: attachments,
                context: toolContext,
                workspaceName: models.panel.workspaceName,
                workspaceMenu: conversationWorkspaceMenu(panel: models.panel, isPanelOpen: isPanelOpen, onViewWorkspace: onViewWorkspace),
                chatActions: { [actions] chat, status in
                    AnyView(ChatActionsMenuContent(chat: chat, surface: .topBar, actions: actions, liveStatus: status))
                },
                onOpenParent: onOpenParent,
                unarchive: .actions(actions),
                isPanelOpen: isPanelOpen,
                runsModel: false
            )
        }
        .task(id: automationLoadKey) { await loadLinkedAutomations() }
        .task(id: models.conversation.chat?.organizationID) {
            if let organizationID = models.conversation.chat?.organizationID {
                actions.checkShareAuthorization(organizationIDs: [organizationID])
            }
        }
        .environment(\.openToolPreview, OpenToolPreviewAction { [panel = models.panel] target in
            panel.openPreview(target)
        })
    }

    private var offersAutomations: Bool { session.experiments.contains(.chatAutomations) && !session.isDemo }

    /// Only once the project list has its name.
    private var project: ChatOverviewProject? {
        guard let id = models.conversation.chat?.projectID,
              let project = session.agentsList.projects?.first(where: { $0.id == id }) else { return nil }
        return ChatOverviewProject(name: project.name) { onOpenProject(id) }
    }

    private var automations: ChatOverviewAutomations? {
        guard offersAutomations, let chat = models.conversation.chat else { return nil }
        let linked = models.linkedAutomations
        return ChatOverviewAutomations(
            rows: (linked.rows ?? []).map { row in
                .init(
                    id: row.id, name: row.name, isScheduled: row.kind == .schedule,
                    isPaused: !row.isEnabled, createdChat: row.id == chat.automationID
                )
            },
            failed: linked.failed,
            isLoading: linked.isLoading,
            retry: { if !linked.isLoading { Task { await loadLinkedAutomations() } } },
            open: { id in
                onOpenAutomation(AutomationRef(organizationID: chat.organizationID, id: id))
            }
        )
    }

    private var automationLoadKey: AutomationLoadKey {
        AutomationLoadKey(
            chatID: models.chatID,
            organizationID: models.conversation.chat?.organizationID,
            automationID: models.conversation.chat?.automationID,
            isOffline: session.agentsList.isOffline,
            isOffered: offersAutomations
        )
    }

    private func loadLinkedAutomations() async {
        guard let chat = models.conversation.chat,
              offersAutomations,
              !session.agentsList.isOffline else { return }
        await models.linkedAutomations.load(
            chatID: chat.id, organizationID: chat.organizationID, automationID: chat.automationID
        )
    }

    private var toolContext: ToolPresentationContext {
        var context = ToolPresentationContext()
        context.previewAccess = session.previewAccess(models.panel)
        return context
    }
}

/// What the new chat page (screen 09) opens with.
struct NewChatPage {
    /// The workspace of "Attach to a new chat".
    var workspace: Workspace?
    /// The project of "New Chat in Project".
    var project: ChatProject?
    /// The page dictates its prompt and the chat opens in voice mode (the
    /// Talk to Coder intent and control).
    var voiceMode = false
    /// A link's prompt, or the failed build of "Debug with Coder Agents".
    var prefill: NewChatLink.Prefill?
}

/// Screen 09, built once per presentation.
struct NewChatScreen: View {
    let sharesFrom: AppModel?
    @State private var model: NewChatModel
    let startsDictation: Bool
    @State private var startedDictation = false
    let onClose: () -> Void
    let onCreated: (Chat, CreatedFirstMessage?) -> Void

    init(
        sharesFrom: AppModel?,
        session: SignedInSession,
        page: NewChatPage,
        onClose: @escaping () -> Void,
        onCreated: @escaping (Chat, CreatedFirstMessage?) -> Void
    ) {
        self.sharesFrom = sharesFrom
        startsDictation = page.voiceMode
        let model = switch page.prefill {
        case .debugBuild(let id): session.makeNewChat(project: page.project, debugBuildID: id)
        case .prompt(let text): session.makeNewChat(project: page.project, linkPrompt: text)
        case nil: session.makeNewChat(project: page.project)
        }
        if let workspace = page.workspace, model.selectedWorkspaceID != workspace.id { model.toggleWorkspace(workspace) }
        _model = State(initialValue: model)
        self.onClose = onClose
        self.onCreated = onCreated
    }

    var body: some View {
        NewChatView(model: model, onClose: onClose) { chat in
            onCreated(chat, model.createdFirstMessage.flatMap { $0.chatID == chat.id ? $0 : nil })
        }
            .takesShares(from: sharesFrom, into: model)
            .onChange(of: model.isInputDisabled, initial: true) { _, disabled in
                // Once the page has loaded, as the mic button allows.
                guard startsDictation, !startedDictation, !disabled, model.dictation.isSupported else { return }
                startedDictation = true
                model.startDictation()
            }
    }
}

/// Screen 16, built once per push.
struct ProjectScreen: View {
    @State private var model: ProjectPageModel
    private let session: SignedInSession
    let onOpenChat: (Chat) -> Void
    let onOpenAutomation: (Automation) -> Void
    let onNewChat: (ChatProject) -> Void
    let onCovered: (Bool) -> Void
    let onDeleted: () -> Void

    init(
        session: SignedInSession,
        projectID: String,
        onOpenChat: @escaping (Chat) -> Void,
        onOpenAutomation: @escaping (Automation) -> Void,
        onNewChat: @escaping (ChatProject) -> Void,
        onCovered: @escaping (Bool) -> Void,
        onDeleted: @escaping () -> Void
    ) {
        _model = State(initialValue: ProjectPageModel(
            projectID: projectID,
            cache: session.cache,
            service: session.projectsService,
            currentUserID: session.account.userID,
            pins: session.pins,
            drafts: session.formDrafts
        ))
        self.session = session
        self.onOpenChat = onOpenChat
        self.onOpenAutomation = onOpenAutomation
        self.onNewChat = onNewChat
        self.onCovered = onCovered
        self.onDeleted = onDeleted
    }

    var body: some View {
        let names = session.agentsList.modelNames
        ProjectPageView(
            model: model,
            onOpenChat: onOpenChat,
            onNewChat: onNewChat,
            chatRow: { [session] chat, spoken in AnyView(session.projectChatRow(chat, names: names, isActive: false, spoken: spoken)) },
            chatMenu: { [session] chat in AnyView(session.projectChatMenu(chat)) },
            onOpenAutomation: session.offersAutomations ? onOpenAutomation : nil,
            isOffline: session.agentsList.isOffline,
            onCovered: onCovered,
            onDeleted: onDeleted
        )
    }
}

extension SignedInSession {
    /// A chat on its project's page and below the project in the column.
    func projectChatRow(
        _ chat: Chat, names: ChatModelNames, isActive: Bool, spoken: [String],
        isExpanded: Bool? = nil, onToggleExpanded: @escaping () -> Void = {}
    ) -> ChatRowView {
        ChatRowView(
            chat: chat, isActive: isActive, modelName: names.name(for: chat.lastModelConfigID), now: .now,
            isExpanded: isExpanded, onToggleExpanded: onToggleExpanded, isStale: agentsList.isStale, isMissing: agentsList.isMissing(chat), spokenDetails: spoken
        )
    }

    func projectChatMenu(_ chat: Chat) -> ChatActionsMenuContent {
        ChatActionsMenuContent(chat: chat, surface: .projectRow, actions: chatActions)
    }
}

/// Screen 22, built once per push.
struct WorkspaceScreen: View {
    @State private var model: WorkspaceDetailModel
    let onAttachToChat: ((Workspace) -> Void)?
    let onDebugBuild: ((WorkspaceBuild) -> Void)?
    let onOpenChat: (Chat) -> Void
    let onDeleted: () -> Void

    init(
        session: SignedInSession,
        route: SignedInShell.WorkspaceRoute,
        onAttachToChat: ((Workspace) -> Void)?,
        onDebugBuild: ((WorkspaceBuild) -> Void)?,
        onOpenChat: @escaping (Chat) -> Void,
        onDeleted: @escaping () -> Void
    ) {
        _model = State(initialValue: WorkspaceDetailModel(
            ownerName: route.owner,
            workspaceName: route.name,
            actions: session.workspaceActions,
            service: session.workspacesService,
            canUseAgents: session.canUseAgents == true,
            portPreferences: session.portPreferences
        ))
        self.onAttachToChat = onAttachToChat
        self.onDebugBuild = onDebugBuild
        self.onOpenChat = onOpenChat
        self.onDeleted = onDeleted
    }

    var body: some View {
        WorkspaceDetailView(
            model: model, onAttachToChat: onAttachToChat, onOpenChat: onOpenChat, onDebugBuild: onDebugBuild, onDeleted: onDeleted
        )
    }
}

extension ConversationUnarchive {
    /// The header menu's rule and mutation (`ChatMenu.showsUnarchive`).
    static func actions(_ actions: ChatActionsModel) -> ConversationUnarchive {
        ConversationUnarchive(
            isAllowed: { actions.menu(for: $0, surface: .topBar).showsUnarchive },
            perform: { await actions.settleUnarchive($0) }
        )
    }
}
