import SwiftUI

/// The web's `StatusIndicator` variants (`StatusIndicator.tsx:14-19`). The
/// mapping from a workspace's status and health lives with the workspace
/// feature (docs/08 section 2); DesignKit only draws it.
public enum WorkspaceStatusVariant: Equatable, Sendable {
    case success
    case failed
    case inactive
    case warning
    case pending

    public var textColor: Color {
        switch self {
        case .success: CoderColor.success
        case .failed: CoderColor.destructive
        case .inactive: CoderColor.contentSecondary
        case .warning: CoderColor.warning
        case .pending: CoderColor.highlightSky
        }
    }

    /// The dot fill (`dotVariants`).
    public var dotColor: Color {
        switch self {
        case .success: CoderColor.success
        case .failed: CoderColor.destructive
        case .inactive: CoderColor.contentSecondary
        case .warning: CoderColor.borderWarning
        case .pending: CoderColor.highlightSky
        }
    }

    /// The dot ring, used as the badge fill.
    public var fillColor: Color {
        switch self {
        case .success: CoderColor.surfaceGreen
        case .failed: CoderColor.surfaceDestructive
        case .inactive: CoderColor.surfaceTertiary
        case .warning: CoderColor.surfaceOrange
        case .pending: CoderColor.surfaceSky
        }
    }
}

/// The badge's leading mark, following the design: a dot when running, a
/// spinner while a build is in progress, a warning glyph on failure.
public enum WorkspaceStatusMark: Equatable, Sendable {
    case none
    case dot
    case spinner
    case warning
}

public struct WorkspaceStatusBadge: View {
    let label: String
    let variant: WorkspaceStatusVariant
    let mark: WorkspaceStatusMark

    public init(label: String, variant: WorkspaceStatusVariant, mark: WorkspaceStatusMark) {
        self.label = label
        self.variant = variant
        self.mark = mark
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isStatusStale) private var isStatusStale

    public var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            // One line cut "Position in queue: 3" to "Position in…";
            // wrapped, a rounded rectangle keeps the badge's shape.
            ViewThatFits(in: .horizontal) {
                badge(lineLimit: 1, in: Capsule())
                badge(lineLimit: nil, in: RoundedRectangle(cornerRadius: CoderMetrics.space12, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            badge(lineLimit: 1, in: Capsule())
        }
    }

    private func badge(lineLimit: Int?, in shape: some Shape) -> some View {
        let displayMark = isStatusStale && mark == .spinner ? WorkspaceStatusMark.none : mark
        return HStack(spacing: 6) {
            switch displayMark {
            case .dot:
                Circle().fill(variant.dotColor).frame(width: CoderMetrics.statusDot, height: CoderMetrics.statusDot)
            case .spinner:
                WorkingSpinner(color: variant.textColor, size: 13)
            case .warning:
                Image(systemName: "exclamationmark.triangle").imageScale(.small).foregroundStyle(variant.textColor)
            case .none:
                EmptyView()
            }
            Text(label)
                .coderTextStyle(.code)
                .foregroundStyle(variant.textColor)
                .lineLimit(lineLimit)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(shape.fill(variant.fillColor))
        .accessibilityElement(children: .combine)
    }
}
