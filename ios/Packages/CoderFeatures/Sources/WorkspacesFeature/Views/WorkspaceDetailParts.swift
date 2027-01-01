import CoderModels
import DesignKit
import SwiftUI

/// Scripts still running, or that starting went wrong (`AgentRow.tsx:495-525`).
struct AgentLogsBadgeView: View {
    let badge: AgentLogsBadge

    var body: some View {
        switch badge {
        case .none:
            EmptyView()
        case .running(let count):
            HStack(spacing: CoderMetrics.space4) {
                ProgressView().controlSize(.mini)
                Text(verbatim: "\(count)")
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.format("agentLogs.running", count))
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CoderColor.warning)
                .accessibilityLabel(L10n.string("agentLogs.problem"))
        }
    }
}

/// The detail screen's capsule buttons (screen 22): tighter than the
/// DesignKit action styles so three fit across a phone.
struct DetailActionStyle: ButtonStyle {
    let prominent: Bool
    var height: CGFloat = 52
    var horizontalPadding: CGFloat = CoderMetrics.space12
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        // A wrapped label in a capsule reads as a lozenge, so accessibility
        // sizes use DesignKit's rounded rectangle.
        if dynamicTypeSize.isAccessibilitySize {
            styled(configuration, in: RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous))
        } else {
            styled(configuration, in: Capsule())
        }
    }

    private func styled(_ configuration: Configuration, in shape: some Shape) -> some View {
        configuration.label
            .coderTextStyle(.rowTitle, size: 17)
            .foregroundStyle(prominent ? CoderColor.contentInvert : CoderColor.contentPrimary)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: height)
            .background(shape.fill(prominent ? CoderColor.surfaceInvertPrimary : CoderColor.surfaceTertiary))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// An icon and title that shrink a little before they truncate, which
/// only happens when one button is wider than the whole row. At
/// accessibility sizes the title wraps instead ("Update and r…").
struct ActionButtonLabel: View {
    let title: String
    let systemImage: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: systemImage)
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
            }
        }
        .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? CoderMetrics.space8 : 0)
        .frame(maxWidth: .infinity)
    }
}

/// Marks the button that moves to the front when the action row wraps.
struct ActionRowLeadsWhenWrapped: LayoutValueKey {
    static let defaultValue = false
}

/// Screen 22's action row: buttons in the web's order, wrapping onto a new
/// row like the web's `flex-wrap` (`WorkspaceActions.tsx:166-169`) instead
/// of truncating. Each row's buttons get their natural width plus an equal
/// share of the row's leftover width. Screen 22 ends its one row with the
/// prominent Terminal; once the row wraps, Terminal leads so it does not
/// end up last in a grid.
struct ActionRowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let natural = rows.map { $0.natural + spacing * CGFloat(max($0.indices.count - 1, 0)) }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? natural, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            let available = bounds.width - spacing * CGFloat(row.indices.count - 1)
            let extra = max(available - row.natural, 0) / CGFloat(row.indices.count)
            var x = bounds.minX
            for (index, natural) in zip(row.indices, row.widths) {
                let width = min(natural + extra, bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: row.height))
                x += width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var widths: [CGFloat] = []
        var natural: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        // A button wider than the row gets the row's width, so it is
        // measured there: a label that wraps (accessibility sizes) is taller.
        let sizes = subviews.map { subview in
            let natural = subview.sizeThatFits(.unspecified)
            guard natural.width > width else { return natural }
            return CGSize(width: width, height: subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
        }
        let oneRow = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0))
        var order = Array(subviews.indices)
        if oneRow > width, let lead = order.firstIndex(where: { subviews[$0][ActionRowLeadsWhenWrapped.self] }) {
            order.insert(order.remove(at: lead), at: 0)
        }
        var rows: [Row] = []
        var current = Row()
        for index in order {
            let size = sizes[index]
            let needed = current.natural + spacing * CGFloat(current.indices.count) + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.indices.append(index)
            current.widths.append(size.width)
            current.natural += size.width
            current.height = max(current.height, size.height)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// A row's leading symbol. At accessibility sizes the symbol outgrows its
/// 24 pt column and runs into the title, or squeezes it until a word
/// breaks, so it is left out; the row's text still says what it is.
struct DetailRowIcon: View {
    let systemName: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Image(systemName: systemName)
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: 24)
                .accessibilityHidden(true)
        }
    }
}

/// An app or port row of the "Open" section. At accessibility sizes the
/// title wraps and the detail goes under it: on one line, the title
/// truncates after its first word.
struct OpenRow: View {
    let systemImage: String
    let title: String
    let detail: String?
    /// Why the row does not open.
    var note: String?
    let isEnabled: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            DetailRowIcon(systemName: systemImage)
            if let note {
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                    Text(verbatim: note)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                    titleText.fixedSize(horizontal: false, vertical: true)
                    detailText?.fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            } else {
                titleText.lineLimit(1)
                Spacer(minLength: 0)
                detailText?.lineLimit(1)
            }
            if isEnabled {
                Image(systemName: "arrow.up.right.square")
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private var titleText: some View {
        Text(verbatim: title)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    private var detailText: (some View)? {
        detail.map {
            Text(verbatim: $0)
                .coderTextStyle(.code, size: 14)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// The agent's metadata items as tiles; a bar only for a percentage or a ratio.
struct MetadataTiles: View {
    let items: [AgentMetadataItem]

    var body: some View {
        MetadataGrid(spacing: CoderMetrics.space16) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: item.label)
                        .coderTextStyle(.label)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(2)
                    TileValue(text: item.status == .loading ? "…" : item.value)
                        .coderTextStyle(.rowTitle, size: 17)
                        .foregroundStyle(item.status == .error ? CoderColor.destructive : item.status == .stale ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                    if let meter = item.meter {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(CoderColor.surfaceTertiary)
                                Capsule().fill(CoderColor.contentLink).frame(width: proxy.size.width * min(max(meter, 0), 1))
                            }
                        }
                        .frame(height: 6)
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, CoderMetrics.space12)
    }
}

/// A tile's value on one line, or else broken only between words: a
/// squeezed Text breaks inside a number ("41/10" over "0 GB"), so each
/// word stays whole and shrinks if it alone is too wide.
private struct TileValue: View {
    let text: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: text).lineLimit(1)
            FlowRow(spacing: CoderMetrics.space4, lineSpacing: 0) {
                ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
                    Text(verbatim: String(word)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
    }
}

/// The chat bound to this workspace (docs/10 screen 22, "Agent chats here").
/// At accessibility sizes the title and summary wrap and the diff goes
/// under them: on one line, the title shows only its first word.
struct WorkspaceChatRow: View {
    let chat: Chat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space12) {
                    ChatStatusGlyph(chat.shownStatus)
                    VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                        title.fixedSize(horizontal: false, vertical: true)
                        summary?.fixedSize(horizontal: false, vertical: true)
                        if chat.shownStatus == .requiresAction { NeedsYouBadge() }
                        diff
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: CoderMetrics.space12) {
                    ChatStatusGlyph(chat.shownStatus)
                    VStack(alignment: .leading, spacing: 2) {
                        title.lineLimit(1)
                        summary?.lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if chat.shownStatus == .requiresAction { NeedsYouBadge() }
                    diff
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var title: some View {
        Text(verbatim: chat.title)
            .coderTextStyle(.rowTitle)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    private var summary: (some View)? {
        chat.lastTurnSummary.flatMap { $0.isEmpty ? nil : $0 }.map { summary in
            Text(verbatim: summary)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    @ViewBuilder
    private var diff: some View {
        if let diff = chat.diffStatus, diff.additions > 0 || diff.deletions > 0 {
            HStack(spacing: 6) {
                Text(verbatim: "+\(diff.additions)").foregroundStyle(CoderColor.gitAddedBright)
                Text(verbatim: "\u{2212}\(diff.deletions)").foregroundStyle(CoderColor.gitDeletedBright)
            }
            .coderTextStyle(.code, size: 13)
        }
    }
}

/// Lays its children out in rows, wrapping when the width runs out.
/// Three equal columns, or two when the widest tile would not fit; text then
/// wraps to a second line. The web wraps tiles at their natural width
/// (`AgentMetadata.tsx`), and real templates have labels such as
/// "MEMORY USAGE (HOST)" that a fixed three column grid truncates.
struct MetadataGrid: Layout {
    var spacing: CGFloat
    var maxColumns = 3

    private func columns(for width: CGFloat, subviews: Subviews) -> Int {
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        guard widest > 0 else { return maxColumns }
        let fitting = Int(((width + spacing) / (widest + spacing)).rounded(.down))
        return min(maxColumns, max(min(2, subviews.count), fitting))
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let count = columns(for: width, subviews: subviews)
        let columnWidth = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
        var frames: [CGRect] = []
        var y: CGFloat = 0
        for rowStart in stride(from: 0, to: subviews.count, by: count) {
            let row = rowStart..<min(rowStart + count, subviews.count)
            let heights = row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height }
            let rowHeight = heights.max() ?? 0
            for (offset, index) in row.enumerated() {
                let x = CGFloat(offset) * (columnWidth + spacing)
                frames.append(CGRect(x: x, y: y, width: columnWidth, height: heights[index - rowStart]))
            }
            y += rowHeight + spacing
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let height = frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }
}
