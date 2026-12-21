import SwiftUI

/// Screen 06's icons for the notification toggles, which Settings repeats.
public struct NotificationKindGlyph: View {
    public enum Kind: Sendable {
        case question
        case finishedTurn
        case buildFailure
    }

    let kind: Kind

    public init(_ kind: Kind) {
        self.kind = kind
    }

    public var body: some View {
        Group {
            switch kind {
            case .question:
                // The design's waiting dot.
                Circle().frame(width: 9, height: 9)
                    .padding(7.5)
                    .background(CoderColor.surfaceTertiary, in: Circle())
                    .foregroundStyle(CoderColor.contentLink)
            case .finishedTurn:
                Image(systemName: "checkmark").font(.system(size: 20))
                    .foregroundStyle(CoderColor.contentSecondary)
            case .buildFailure:
                Image(systemName: "exclamationmark.triangle").font(.system(size: 20))
                    .foregroundStyle(CoderColor.destructive)
            }
        }
        .frame(width: 24)
        .accessibilityHidden(true)
    }
}
