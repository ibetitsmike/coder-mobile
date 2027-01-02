import CoderDemo
import DesignKit
import SwiftUI

/// The demo's deployment has no web pages, and its sample data points at
/// none. Views hide their own links to it (`showsDeploymentLinks`); a link
/// that reaches `openURL` anyway, such as one in a message, opens nothing.
enum DemoLinks {
    static func opens(_ url: URL) -> Bool {
        url.host() != DemoServer.baseURL.host()
    }
}

extension View {
    /// Marks a demo session with a "Demo" badge, which leaves it, and keeps
    /// every link inside it away from the demo's host.
    @ViewBuilder
    func demoSession(_ isDemo: Bool, exit: @escaping @MainActor () -> Void) -> some View {
        if isDemo {
            environment(\.accountBadge, String(localized: "Demo"))
                .environment(\.exitDemo, ExitDemoAction(exit))
                .environment(\.showsDeploymentLinks, false)
                .environment(\.openURL, OpenURLAction { DemoLinks.opens($0) ? .systemAction : .discarded })
        } else {
            self
        }
    }
}
