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

extension View {
    /// Runs the action of the button that creates instead of selecting it, which the system's bar
    /// would do even when the selection of the `TabView` stays. For the page of a tab.
    func createsFromBar(_ create: ShellCreate?) -> some View {
        background { CreateTapReader(create: create).accessibilityHidden(true) }
    }
}

private struct CreateTapReader: UIViewControllerRepresentable {
    let create: ShellCreate?

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.observer.action = create?.action
        controller.attach()
    }

    final class Controller: UIViewController {
        let observer = Observer()

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            attach()
        }

        func attach() {
            guard viewIfLoaded?.window != nil, let bar = tabBarController, bar.delegate !== observer else { return }
            // Every tab has a reader, and the one of the page on screen answers.
            observer.original = (bar.delegate as? Observer)?.original ?? bar.delegate as? NSObject
            bar.delegate = observer
        }
    }

    /// SwiftUI's own delegate still gets every other call.
    final class Observer: NSObject, UITabBarControllerDelegate {
        nonisolated(unsafe) weak var original: NSObject?
        var action: (() -> Void)?

        func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
            if let action, tab === tabBarController.tabs.last {
                action()
                return false
            }
            return (original as? any UITabBarControllerDelegate)?
                .tabBarController?(tabBarController, shouldSelectTab: tab) ?? true
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}
