import CoderModels
import SwiftUI

/// The second, smaller icon at the start of a chat row's subtitle
/// (docs/09 Chat status, docs/06 section 3.2).
public enum PullRequestIndicator: Hashable, Sendable {
    case open
    case draft
    case merged
    case closed
    case count(Int)

    public var accessibilityLabel: String {
        switch self {
        case .open: DK.string("pr.open")
        case .draft: DK.string("pr.draft")
        case .merged: DK.string("pr.merged")
        case .closed: DK.string("pr.closed")
        case .count(let n): DK.format("pr.count", n)
        }
    }

    public var color: Color {
        switch self {
        case .open: CoderColor.gitAddedBright
        case .merged: CoderColor.gitMergedBright
        case .closed: CoderColor.gitDeletedBright
        case .draft, .count: CoderColor.contentSecondary
        }
    }

    public var symbolName: String {
        self == .merged ? "arrow.triangle.merge" : "arrow.triangle.pull"
    }
}

extension PullRequestIndicator {
    /// `getPRIconConfig` (`ChatsSidebar/tree/statusConfig.ts:57-90`): nil
    /// for a row without a pull request state.
    public init?(diffStatus: ChatDiffStatus?) {
        guard let state = diffStatus?.pullRequestState, !state.isEmpty else { return nil }
        if state == "merged" {
            self = .merged
        } else if state == "closed" {
            self = .closed
        } else {
            self = diffStatus?.pullRequestDraft == true ? .draft : .open
        }
    }
}

public struct PullRequestGlyph: View {
    let indicator: PullRequestIndicator
    let scale: Image.Scale

    /// `scale` is relative to the surrounding font, so the glyph follows
    /// Dynamic Type. `.medium` leads a label, as the web's 14 px icon leads
    /// 12 px text; `.small` sits in a subtitle.
    public init(_ indicator: PullRequestIndicator, scale: Image.Scale = .small) {
        self.indicator = indicator
        self.scale = scale
    }

    public var body: some View {
        HStack(spacing: 2) {
            if case .count(let n) = indicator {
                Text(n, format: .number).coderTextStyle(.meta)
            }
            Image(systemName: indicator.symbolName)
                .imageScale(scale)
        }
        .foregroundStyle(indicator.color)
        .accessibilityElement()
        .accessibilityLabel(indicator.accessibilityLabel)
    }
}

/// The pull request of a chat in a list, as large as the text beside it.
public struct PullRequestMark: View {
    let indicator: PullRequestIndicator
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 14

    public init(_ indicator: PullRequestIndicator) {
        self.indicator = indicator
    }

    public var body: some View {
        HStack(spacing: 2) {
            if case .count(let n) = indicator { Text(n, format: .number) }
            Image(indicator == .merged ? "Lucide-git-merge" : "Lucide-git-pull-request", bundle: .module)
                .resizable()
                .renderingMode(.template)
                .frame(width: size, height: size)
        }
        .foregroundStyle(indicator.color)
        .accessibilityElement()
        .accessibilityLabel(indicator.accessibilityLabel)
    }
}

/// "+{additions}" and a minus sign (U+2212) followed by deletions
/// (docs/06 section 3.3). Signs carry the meaning as well as color.
/// It never wraps: squeezed, the counts break inside a number ("+31"
/// over "8"), so a crowded row moves it rather than narrowing it.
public struct DiffStatText: View {
    let additions: Int
    let deletions: Int

    public init(additions: Int, deletions: Int) {
        self.additions = additions
        self.deletions = deletions
    }

    public var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: "+\(additions)").foregroundStyle(CoderColor.gitAddedBright)
            Text(verbatim: "\u{2212}\(deletions)").foregroundStyle(CoderColor.gitDeletedBright)
        }
        .coderTextStyle(.meta)
        .monospacedDigit()
        .fixedSize()
    }
}
