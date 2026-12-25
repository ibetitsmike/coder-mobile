#if DEBUG
import SwiftUI
import WidgetKit

/// The Home Screen widget at its iPhone sizes, light and dark. Opening a
/// screen also hands its content to a widget on the Home Screen.
@MainActor
enum AgentsWidgetHarness {
    static let screenIDs = ["Debug-Widget", "Debug-Widget-Many", "Debug-Widget-Stale", "Debug-Widget-Empty", "Debug-Widget-Locked", "Debug-Widget-SignedOut"]

    static func screen(_ id: String) -> AnyView {
        let snapshot = snapshot(id)
        return AnyView(HarnessWidgets(snapshot: snapshot).onAppear {
            guard let store = Bundle.main.bundleIdentifier.flatMap(AgentsWidgetStore.init(appID:)) else { return }
            if let snapshot { store.save(snapshot) } else { store.clear() }
            WidgetCenter.shared.reloadTimelines(ofKind: AgentsWidgetSnapshot.kind)
        })
    }

    private static func snapshot(_ id: String) -> AgentsWidgetSnapshot? {
        var snapshot = AgentsWidgetSnapshot.sample
        snapshot.checkedAt = .now
        switch id {
        case "Debug-Widget-Many":
            snapshot.host = "dev.agents.internal.coder.example.com"
            snapshot.chats = (1...AgentsWidgetSnapshot.maxChats).map {
                .init(id: "sample-\($0)", title: "Fix the flaky workspace build test on Windows runners", phase: $0 < 3 ? .needsYou : .working)
            }
        case "Debug-Widget-Stale":
            snapshot.checkedAt = .now.addingTimeInterval(-3600)
            snapshot.chats.reverse()
        case "Debug-Widget-Empty": snapshot.chats = []
        case "Debug-Widget-Locked": (snapshot.host, snapshot.chats) = (nil, [])
        case "Debug-Widget-SignedOut": return nil
        default: break
        }
        return snapshot
    }
}

private struct HarnessWidgets: View {
    let snapshot: AgentsWidgetSnapshot?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    widget(.systemSmall, height: 158, .dark)
                    widget(.systemSmall, height: 158, .light)
                }
                widget(.systemMedium, height: 158, .dark)
                widget(.systemMedium, height: 158, .light)
                widget(.systemLarge, height: 354, .dark)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.35))
    }

    private func widget(_ family: WidgetFamily, height: CGFloat, _ scheme: ColorScheme) -> some View {
        AgentsWidgetView(snapshot: snapshot, family: family, date: .now)
            .padding(16)
            .frame(width: family == .systemSmall ? 158 : 338, height: height)
            .background(WidgetPalette.surface, in: .rect(cornerRadius: 24))
            .environment(\.colorScheme, scheme)
    }
}
#endif
