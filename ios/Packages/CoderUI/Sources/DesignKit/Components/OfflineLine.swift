import Foundation
import SwiftUI

/// What is on screen can be old (DECISIONS.md P82). savedAt is when the server last confirmed it.
public struct OfflineLine: View {
    let savedAt: Date?

    public init(savedAt: Date?) {
        self.savedAt = savedAt
    }

    public nonisolated static func text(savedAt: Date?, now: Date) -> String {
        guard let savedAt else { return DK.string("offline.line") }
        if now.timeIntervalSince(savedAt) < 60 {
            return DK.string("offline.saved.recently")
        }
        let style = Date.AnchoredRelativeFormatStyle(anchor: savedAt, presentation: .numeric, unitsStyle: .wide)
        return DK.format("offline.saved", style.format(now))
    }

    public var body: some View {
        TimelineView(.everyMinute) { timeline in
            // The first date is the start of the current minute, which can be before savedAt.
            Label(Self.text(savedAt: savedAt, now: max(timeline.date, .now)), systemImage: "wifi.slash")
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

extension View {
    public func offlineBannerLayout() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CoderMetrics.listMargin)
            .padding(.vertical, CoderMetrics.space8)
            // A color background fills the safe area by default, which here
            // is the bar and large title above the inset.
            .background(CoderColor.surfaceTertiary, ignoresSafeAreaEdges: [])
    }
}
