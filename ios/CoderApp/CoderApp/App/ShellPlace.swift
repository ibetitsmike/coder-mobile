import DesignKit

/// The user's place in the signed-in shell.
struct ShellPlace: Equatable {
    var tab: SignedInShell.TabID = .agents {
        didSet {
            if tab == .settings, oldValue != .settings { tabBeforeSettings = oldValue }
        }
    }

    /// Compact only: Settings lies over the tab, so closing it shows the page before.
    private(set) var showsSettings = false
    /// Compact only: the account panel.
    var showsPanel = false
    private var tabBeforeSettings: SignedInShell.TabID = .agents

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

    mutating func fold(into layout: ShellLayout) {
        switch layout {
        case .compact:
            if tab == .settings { tab = tabBeforeSettings; showsSettings = true }
        case .regular:
            showsPanel = false
            if showsSettings { showsSettings = false; tab = .settings }
        }
    }
}
