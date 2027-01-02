import DesignKit
import SettingsFeature

/// The user's place in the signed-in shell.
struct ShellPlace: Equatable {
    var tab: SignedInShell.TabID = .agents {
        didSet {
            guard tab == .settings, oldValue != .settings else { return }
            tabBeforeSettings = oldValue
            if keptDetail == nil { keptDetail = oldValue }
        }
    }

    /// Regular only: the place whose pages the right side shows while the list is another's.
    private var keptDetail: SignedInShell.TabID?

    /// The place on the right side of the regular layout. On compact it is the tab.
    var detail: SignedInShell.TabID { tab == .settings ? .settings : keptDetail ?? tab }

    /// Compact only: Settings lies over the tab, so closing it shows the page before.
    private(set) var showsSettings = false
    /// The account panel.
    var showsPanel = false
    private var tabBeforeSettings: SignedInShell.TabID = .agents

    var agents: [SignedInShell.AgentsRoute] = [] { didSet { dropCovered() } }
    var projects: [SignedInShell.AgentsRoute] = [] { didSet { dropCovered() } }
    var automations: [SignedInShell.AgentsRoute] = [] { didSet { dropCovered() } }

    /// A page that has opened one of its own over itself, such as a project's instructions. The stacks
    /// do not know that one. It has the system's Back, which also knows when it may not go.
    private var covered: SignedInShell.AgentsRoute?

    /// A navigation stack keeps the page that lies over its root when the root changes. A new count
    /// builds the stack again.
    private(set) var coversLeft = 0

    mutating func setCovered(_ route: SignedInShell.AgentsRoute, _ isCovered: Bool) {
        if isCovered { covered = route } else if covered == route { covered = nil }
    }

    /// The page on screen is one that the stacks do not know.
    var isCovered: Bool { covered != nil && path.last == covered }

    private mutating func dropCovered() {
        guard let covered, !(agents + projects + automations).contains(covered) else { return }
        self.covered = nil
        coversLeft += 1
    }

    typealias Stack = WritableKeyPath<ShellPlace, [SignedInShell.AgentsRoute]>

    private static var stacks: [Stack] { [\.agents, \.projects, \.automations] }

    private var stack: Stack? {
        switch detail {
        case .agents: \.agents
        case .projects: \.projects
        case .automations: \.automations
        case .workspaces, .settings: nil
        }
    }

    /// The open pages on screen.
    var path: [SignedInShell.AgentsRoute] { stack.map { self[keyPath: $0] } ?? [] }

    /// Compact only: a page or Settings covers the bar. An automation keeps it in its own tab.
    var hidesBar: Bool { showsSettings || path.last.map { tab != .automations || !$0.isAutomation } ?? false }

    /// The conversation on screen. A chat left open under another tab keeps its
    /// draft and scroll position but gets unread dots and notifications.
    var visibleChatID: String? { showsSettings ? nil : path.last?.chatID }

    /// A chat or the new chat page, not a page that lies over a chat.
    var showsMessageField: Bool { visibleChatID != nil || (detail == .agents && agents.isEmpty) }

    var openChatIDs: Set<String> { Set((agents + projects + automations).compactMap(\.chatID)) }

    /// Opens a page over the chat on screen.
    mutating func open(_ route: SignedInShell.AgentsRoute, over chatID: String) {
        guard let stack, self[keyPath: stack].last?.chatID == chatID else { return }
        self[keyPath: stack].append(route)
    }

    /// The column of the regular layout then has the way back, in the place of the workspace's button.
    var hasWorkspaceOverChat: Bool { path.last?.workspace != nil && path.dropLast().last?.chatID != nil }

    /// Back from the workspace, as its page's own button goes.
    mutating func leaveWorkspaceOverChat() {
        guard let stack, hasWorkspaceOverChat else { return }
        self[keyPath: stack].removeLast()
    }

    /// A page lies over another one on the right side.
    var canGoBack: Bool { path.count > 1 && !isCovered }

    /// Escape never leaves a chat: people press it there to end typing or to close a menu.
    var escapeGoesBack: Bool { canGoBack && path.last?.chatID == nil }

    mutating func goBack() {
        guard let stack, canGoBack else { return }
        self[keyPath: stack].removeLast()
    }

    /// A chat that is open in the stack is gone back to, since its screens would share one model.
    mutating func openChat(_ chatID: String, in stack: Stack) {
        if let index = self[keyPath: stack].firstIndex(of: .chat(chatID)) {
            self[keyPath: stack].removeSubrange((index + 1)...)
        } else {
            self[keyPath: stack].append(.chat(chatID))
        }
    }

    /// Opens a new chat over its project, if that is the page on screen.
    mutating func openChat(_ chatID: String, overProject projectID: String) -> Bool {
        guard let stack, self[keyPath: stack].last == .project(projectID) else { return false }
        openChat(chatID, in: stack)
        return true
    }

    mutating func leaveProject(_ projectID: String) {
        for stack in Self.stacks { self[keyPath: stack].removeAll { $0 == .project(projectID) } }
    }

    mutating func leaveWorkspace(_ route: SignedInShell.WorkspaceRoute) {
        for stack in Self.stacks { self[keyPath: stack].removeAll { $0.workspace == route } }
    }

    /// Leaves the open chats that `isGone` names. A project or an automation below stays open, and so
    /// does a page over the chat.
    mutating func leaveChats(where isGone: (String) -> Bool) {
        if let id = agents.last?.chatID, isGone(id) { agents = [] }
        if let id = projects.last?.chatID, isGone(id) { projects = Array(projects.prefix { $0.chatID == nil }) }
        if let id = automations.last?.chatID, isGone(id) { automations = Array(automations.prefix { $0.chatID == nil }) }
        for stack in Self.stacks { self[keyPath: stack].removeAll { $0.chatID.map(isGone) ?? false } }
    }

    mutating func show(_ tab: SignedInShell.TabID) {
        self.tab = tab
        keptDetail = nil
        showsSettings = false
        showsPanel = false
    }

    /// Another list beside the page that is open.
    mutating func showList(_ tab: SignedInShell.TabID) {
        let detail = keptDetail ?? self.tab
        show(tab)
        if detail != tab { keptDetail = detail }
    }

    /// Another place's page: on compact in its tab, on regular beside the list that is there.
    mutating func showPage(of tab: SignedInShell.TabID, in layout: ShellLayout) {
        guard layout == .regular, self.tab != .settings, self.tab != tab else { return show(tab) }
        keptDetail = tab
        showsPanel = false
    }

    /// The right side holds one page, so the ones it replaced close.
    mutating func closeHiddenPages() {
        guard detail != .settings else { return }
        if detail != .agents { agents = [] }
        if detail != .projects { projects = [] }
        if detail != .automations { automations = [] }
    }

    mutating func openSettings(in layout: ShellLayout) {
        showsPanel = false
        switch layout {
        case .compact: showsSettings = true
        case .regular: tab = .settings
        }
    }

    mutating func closeSettings() { showsSettings = false }

    /// The user may not use Agents.
    mutating func leaveAgents() {
        if tab == .agents { tab = .workspaces }
        if tabBeforeSettings == .agents { tabBeforeSettings = .workspaces }
        if keptDetail == .agents { keptDetail = tab == .settings ? .workspaces : nil }
    }

    /// The deployment no longer has automations.
    mutating func leaveAutomations() {
        if tab == .automations { tab = .agents }
        if tabBeforeSettings == .automations { tabBeforeSettings = .agents }
        if keptDetail == .automations { keptDetail = tab == .settings ? .agents : nil }
        automations = []
        // An automation can also lie over a chat or a project.
        for stack in [\ShellPlace.agents, \.projects] {
            self[keyPath: stack] = Array(self[keyPath: stack].prefix { if case .automation = $0 { false } else { true } })
        }
    }

    /// The page on screen stays when a Duo opens or closes. The list becomes that page's, and Settings has another place.
    @MainActor mutating func fold(into layout: ShellLayout, settings: SettingsNavigation) {
        switch layout {
        case .compact:
            let wasSettings = tab == .settings
            tab = keptDetail ?? (wasSettings ? tabBeforeSettings : tab)
            keptDetail = nil
            guard wasSettings else { return }
            showsSettings = true
        case .regular:
            guard showsSettings else { return }
            tab = .settings
            showsSettings = false
        }
        settings.fold(into: layout)
    }
}
