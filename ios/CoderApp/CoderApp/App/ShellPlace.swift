import DesignKit
import SettingsFeature

/// The user's place in the signed-in shell.
struct ShellPlace: Equatable {
    var tab: SignedInShell.TabID = .agents {
        didSet {
            if tab == .settings, oldValue != .settings { tabBeforeSettings = oldValue }
        }
    }

    /// Compact only: Settings lies over the tab, so closing it shows the page before.
    private(set) var showsSettings = false
    /// The account panel.
    var showsPanel = false
    private var tabBeforeSettings: SignedInShell.TabID = .agents

    var agents: [SignedInShell.AgentsRoute] = []
    var projects: [SignedInShell.AgentsRoute] = []
    var automations: [SignedInShell.AgentsRoute] = []

    typealias Stack = WritableKeyPath<ShellPlace, [SignedInShell.AgentsRoute]>

    private var stack: Stack? {
        switch tab {
        case .agents: \.agents
        case .projects: \.projects
        case .automations: \.automations
        case .workspaces, .settings: nil
        }
    }

    /// The open pages of the tab.
    var path: [SignedInShell.AgentsRoute] { stack.map { self[keyPath: $0] } ?? [] }

    /// The conversation on screen. A chat left open under another tab keeps its
    /// draft and scroll position but gets unread dots and notifications.
    var visibleChatID: String? { showsSettings ? nil : path.last?.chatID }

    var openChatIDs: Set<String> { Set((agents + projects + automations).compactMap(\.chatID)) }

    /// Leaves the open chats that `isGone` names. A project or an automation below stays open.
    mutating func leaveChats(where isGone: (String) -> Bool) {
        if let id = agents.last?.chatID, isGone(id) { agents = [] }
        if let id = projects.last?.chatID, isGone(id) { projects = Array(projects.prefix { $0.chatID == nil }) }
        if let id = automations.last?.chatID, isGone(id) { automations = Array(automations.prefix { $0.chatID == nil }) }
    }

    mutating func show(_ tab: SignedInShell.TabID) {
        self.tab = tab
        showsSettings = false
        showsPanel = false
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
    }

    /// The page on screen stays when a Duo opens or closes. Only Settings has another place.
    @MainActor mutating func fold(into layout: ShellLayout, settings: SettingsNavigation) {
        switch layout {
        case .compact:
            guard tab == .settings else { return }
            tab = tabBeforeSettings
            showsSettings = true
        case .regular:
            guard showsSettings else { return }
            tab = .settings
            showsSettings = false
        }
        settings.fold(into: layout)
    }
}
