import DesignKit
import SwiftUI

enum BottomBarTab: CaseIterable {
    case chats, projects, automations, workspaces

    var id: SignedInShell.TabID {
        switch self {
        case .chats: .agents
        case .projects: .projects
        case .automations: .automations
        case .workspaces: .workspaces
        }
    }

    var title: String {
        switch self {
        case .chats: String(localized: "Agents")
        case .projects: String(localized: "Projects")
        case .automations: String(localized: "Automations")
        case .workspaces: String(localized: "Workspaces")
        }
    }

    var icon: Image {
        switch self {
        case .chats: Image(.agents)
        case .projects: Image(systemName: "folder")
        case .automations: Image(systemName: "calendar.badge.clock")
        case .workspaces: Image(systemName: "display")
        }
    }

    func label(needsYou: Int) -> String {
        self == .chats && needsYou > 0 ? "\(title), \(needsYou) needs you" : title
    }
}

/// What the button of the bar or the column creates.
struct ShellCreate {
    let title: LocalizedStringKey
    let icon: Image
    var isEnabled = true
    let action: () -> Void
}

/// What the system's bar can report as selected.
enum BarItem: Hashable {
    case place(SignedInShell.TabID)
    /// Runs an action and is never selected.
    case create
}

/// One place of the phone's bar.
struct PlaceTab<Content: View>: TabContent {
    let tab: BottomBarTab
    var needsYou = 0
    @ViewBuilder let content: Content

    var body: some TabContent<BarItem> {
        Tab(value: BarItem.place(tab.id)) {
            content
        } label: {
            Label { Text(verbatim: tab.title) } icon: { tab.icon }
                .accessibilityLabel(Text(verbatim: tab.label(needsYou: needsYou)))
        }
        .badge(tab == .chats ? needsYou : 0)
    }
}

/// The button that creates, in a circle of its own at the end of the bar.
struct CreateTab: TabContent {
    let create: ShellCreate

    private var role: TabRole {
        if #available(iOS 27, *) { .prominent } else { .search }
    }

    var body: some TabContent<BarItem> {
        Tab(value: BarItem.create, role: role) {
            CoderColor.surfacePrimary.ignoresSafeArea()
        } label: {
            Label { Text(create.title) } icon: { create.icon }
        }
        .disabled(!create.isEnabled)
    }
}
