import CoderModels
import CoderRealtime
import Foundation
import Observation

/// `WatchedPreviewFrame` (`RightPanel/WatchedPreviewFrame.tsx`): counts the
/// changes on disk that reload a preview, and the state its switch shows.
/// It outlives a reload and a reopen of the preview.
@MainActor
@Observable
public final class PreviewAutoRefresh {
    enum Status {
        case watching, reconnecting
        /// The server cannot watch this preview. Reopening it asks again.
        case unavailable
    }

    var isOn = true
    /// Each one reloads the preview.
    private(set) var changes = 0
    private(set) var status = Status.watching
    private(set) var isPartial = false
    private var revision: String?
    @ObservationIgnored private let events: @Sendable () -> AsyncStream<RealtimeEvent>

    init(events: @escaping @Sendable () -> AsyncStream<RealtimeEvent>) {
        self.events = events
    }

    var shouldWatch: Bool { isOn && status != .unavailable }
    /// The switch shows once the server watches the preview.
    var isOffered: Bool { revision != nil || status == .reconnecting }

    var label: String {
        if isOn, status == .reconnecting { return L10n.string("preview.autoRefresh.reconnecting") }
        return L10n.string(isPartial ? "preview.autoRefresh.partial" : "preview.autoRefresh")
    }

    var help: String? {
        if isOn, status == .reconnecting { return L10n.string("preview.autoRefresh.reconnecting.help") }
        return isPartial ? L10n.string("preview.autoRefresh.partial.help") : nil
    }

    /// Changes on disk may not reload the preview now.
    var isLimited: Bool { isOn && help != nil }

    /// Watches while the task runs, which is while the preview is on screen.
    func run() async {
        for await event in events() {
            guard !Task.isCancelled else { return }
            handle(event)
        }
    }

    func handle(_ event: RealtimeEvent) {
        switch event {
        case .open:
            if status == .reconnecting { status = .watching }
        case .frame(let frame):
            guard let event = try? JSONDecoder().decode(AppPreviewWatchEvent.self, from: frame.data), !event.revision.isEmpty else { return }
            // Also after a reconnect: a change meanwhile has a new revision.
            if let revision, revision != event.revision { changes += 1 }
            revision = event.revision
            isPartial = event.truncated ?? false
            status = .watching
        case .disconnected:
            status = .reconnecting
        case .closed:
            status = .unavailable
            revision = nil
            isPartial = false
        case .unauthorized:
            break
        }
    }

    func previewReopened() {
        if status == .unavailable { status = .watching }
    }
}
