import SwiftUI
import WidgetKit

/// The chats that need the user, failed or still work, on the Home Screen.
struct AgentsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AgentsWidgetSnapshot.kind, provider: Provider()) { entry in
            AgentsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Agents")
        .description("See which agents need you and start a new chat.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct AgentsWidgetEntryView: View {
    let entry: Provider.Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        AgentsWidgetView(snapshot: entry.snapshot, family: family, date: entry.date)
            .containerBackground(WidgetPalette.surface, for: .widget)
    }
}

private struct Provider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
        let snapshot: AgentsWidgetSnapshot?
    }

    private var stored: AgentsWidgetSnapshot? {
        let appID = ((Bundle.main.bundleIdentifier ?? "") as NSString).deletingPathExtension
        return AgentsWidgetStore(appID: appID)?.load()
    }

    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: context.isPreview ? stored ?? .sample : stored))
    }

    /// The app reloads the timeline when it writes a new snapshot. Until
    /// then only the snapshot's age changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let snapshot = stored
        var entries = [Entry(date: .now, snapshot: snapshot)]
        if let stale = snapshot?.checkedAt.addingTimeInterval(AgentsWidgetSnapshot.freshness), stale > .now {
            entries.append(Entry(date: stale, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}
