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
    let icon: ImageResource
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
                // The system's bar fills symbols otherwise.
                .environment(\.symbolVariants, .none)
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

    /// The bar draws its own circle in glass and has no way to fill it. It also draws every image in one
    /// color, so the icon is cut out.
    private var disc: UIImage {
        let bounds = CGRect(x: 0, y: 0, width: 52, height: 52)
        return UIGraphicsImageRenderer(bounds: bounds).image { _ in
            UIBezierPath(ovalIn: bounds).fill()
            UIImage(resource: create.icon).draw(in: bounds.insetBy(dx: 14, dy: 14), blendMode: .destinationOut, alpha: 1)
        }
        .withRenderingMode(.alwaysTemplate)
    }

    var body: some TabContent<BarItem> {
        Tab(value: BarItem.create, role: role) {
            CoderColor.surfacePrimary.ignoresSafeArea()
        } label: {
            Label { Text(create.title) } icon: { Image(uiImage: disc) }
        }
        .disabled(!create.isEnabled)
    }
}
