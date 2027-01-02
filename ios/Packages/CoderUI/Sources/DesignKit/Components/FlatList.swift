import SwiftUI

/// The measures of a row in the four lists, which lies flat on the page (DECISIONS O19).
enum FlatRow {
    /// From the row's content to the edge of its fill.
    static let fillInset: CGFloat = 12
    static let verticalInset: CGFloat = 10.5
    static let minHeight: CGFloat = 40
    static let fillRadius: CGFloat = 12

    static func margin(_ layout: ShellLayout) -> CGFloat {
        layout == .regular ? 20 : 24
    }
}

extension View {
    /// A row of the four lists: no card, no line, and a soft fill while it is chosen.
    public func flatRow(isSelected: Bool = false) -> some View {
        modifier(FlatRowLayout(isSelected: isSelected))
    }

    /// Anything else in those lists, in line with the rows.
    public func flatListItem() -> some View {
        modifier(FlatListItem())
    }

    /// For a `ListHeading` inside a button, which keeps the insets to itself.
    public func listHeadingInsets() -> some View {
        modifier(ListHeadingInsets())
    }

    /// The list of one of the four places.
    public func placeListStyle() -> some View {
        // Headers that scroll with their rows, and no shape around a section.
        listStyle(.grouped)
            .listSectionSpacing(0)
            .listSectionMargins(.vertical, 0)
            .contentMargins(.top, -CoderMetrics.space8, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .scrollContentBackground(.hidden)
    }
}

private struct FlatRowLayout: ViewModifier {
    let isSelected: Bool
    @Environment(\.shellLayout) private var layout

    func body(content: Content) -> some View {
        let margin = FlatRow.margin(layout)
        content
            .frame(maxWidth: .infinity, minHeight: FlatRow.minHeight, alignment: .leading)
            .listRowInsets(EdgeInsets(top: FlatRow.verticalInset, leading: margin, bottom: FlatRow.verticalInset, trailing: margin))
            .listRowBackground(
                RoundedRectangle(cornerRadius: FlatRow.fillRadius, style: .continuous)
                    .fill(isSelected ? CoderColor.surfaceSecondary : .clear)
                    .padding(.horizontal, margin - FlatRow.fillInset)
            )
            .listRowSeparator(.hidden)
    }
}

private struct FlatListItem: ViewModifier {
    @Environment(\.shellLayout) private var layout

    func body(content: Content) -> some View {
        let margin = FlatRow.margin(layout)
        content
            .listRowInsets(EdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Fills the row while it is pressed.
public struct FlatRowButtonStyle: ButtonStyle {
    let hasInsets: Bool

    /// `hasInsets` gives the button the insets of a row, for a page that is no `List`.
    public init(hasInsets: Bool = false) {
        self.hasInsets = hasInsets
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: hasInsets ? .infinity : nil, minHeight: hasInsets ? FlatRow.minHeight : nil, alignment: .leading)
            .padding(.horizontal, hasInsets ? FlatRow.fillInset : 0)
            .padding(.vertical, hasInsets ? FlatRow.verticalInset : 0)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: FlatRow.fillRadius, style: .continuous)
                    .fill(configuration.isPressed ? CoderColor.surfaceSecondary : .clear)
                    .padding(.horizontal, hasInsets ? 0 : -FlatRow.fillInset)
                    .padding(.vertical, hasInsets ? 0 : -FlatRow.verticalInset)
            }
    }
}

/// The label over a group of rows in the four lists.
public struct ListHeading: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        ListHeadingText(text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, CoderMetrics.space20)
            .padding(.bottom, 5)
            .listHeadingInsets()
    }
}

private struct ListHeadingInsets: ViewModifier {
    @Environment(\.shellLayout) private var layout

    func body(content: Content) -> some View {
        let margin = FlatRow.margin(layout)
        content.listRowInsets(EdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin))
    }
}

/// The words of a `ListHeading`, for a page that is no `List`.
public struct ListHeadingText: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(verbatim: text)
            .font(.custom(CoderFonts.Face.uiMedium.name, size: 12, relativeTo: .caption))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(CoderColor.contentSecondary)
            .accessibilityLabel(Text(verbatim: text))
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row that still loads, with a symbol or a tile of `markSize`.
public struct FlatRowPlaceholder: View {
    let markSize: CGFloat

    public init(markSize: CGFloat) {
        self.markSize = markSize
    }

    public var body: some View {
        HStack(spacing: CoderMetrics.space12) {
            RoundedRectangle(cornerRadius: 6).frame(width: markSize, height: markSize)
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                Capsule().frame(maxWidth: 180).frame(height: 12)
                Capsule().frame(width: 96, height: 10)
            }
        }
        .foregroundStyle(CoderColor.surfaceSecondary)
        .flatRow()
        .accessibilityHidden(true)
    }
}

/// Opens and closes what lies below a row.
public struct RowDisclosure: View {
    let isExpanded: Bool
    let toggle: () -> Void

    public init(isExpanded: Bool, toggle: @escaping () -> Void) {
        self.isExpanded = isExpanded
        self.toggle = toggle
    }

    public var body: some View {
        Button(action: toggle) {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .hoverEffect(.highlight)
        .padding(.horizontal, -10)
    }
}

/// The picture of a workspace or project in its row: its icon, or letters.
public struct RowTile: View {
    public static let size: CGFloat = 40
    let letters: String
    let icon: String
    @Environment(\.remoteIcons) private var store

    public init(letters: String, icon: String) {
        self.letters = letters.uppercased()
        self.icon = icon
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous)
        Group {
            if let image = store?.image(for: icon) {
                Image(uiImage: image).resizable().interpolation(.high).scaledToFit().frame(width: 24, height: 24)
            } else {
                Text(verbatim: letters)
                    .coderTextStyle(.rowTitle, size: 14)
                    // The tile does not grow with the text.
                    .dynamicTypeSize(.large)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .background(shape.fill(CoderColor.surfaceSecondary))
        .overlay(shape.strokeBorder(CoderColor.border))
        .accessibilityHidden(true)
        .task(id: icon) { store?.load(icon) }
    }
}

/// The second line of a row. It is one line in which the text is cut first,
/// then the name; at accessibility sizes the parts wrap.
public struct RowDetails<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(spacing: CGFloat = CoderMetrics.space8, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(FlowRow(spacing: spacing, lineSpacing: 2)) : AnyLayout(DetailLine(spacing: spacing))
        layout { content }
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
            .lineLimit(1, atAccessibilitySizes: 8)
    }
}

/// What gives way in a `RowDetails` line. The last one goes first.
public enum RowDetailRank: Int, Comparable, Sendable {
    case fixed, name, text

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

private struct RowDetailRankKey: LayoutValueKey {
    static let defaultValue = RowDetailRank.fixed
}

extension View {
    public func rowDetailRank(_ rank: RowDetailRank) -> some View {
        layoutValue(key: RowDetailRankKey.self, value: rank)
    }
}

struct DetailLine: Layout {
    let spacing: CGFloat
    /// Less than this shows no more than an ellipsis.
    static let leastWidth: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = sizes(width: proposal.width ?? .infinity, subviews: subviews).compactMap(\.self)
        return CGSize(
            width: sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1)),
            height: sizes.map(\.height).max() ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, size) in zip(subviews, sizes(width: bounds.width, subviews: subviews)) {
            guard let size else {
                // A layout cannot leave a child out.
                view.place(at: CGPoint(x: -10_000, y: bounds.minY), proposal: .zero)
                continue
            }
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }

    private func sizes(width: CGFloat, subviews: Subviews) -> [CGSize?] {
        Self.widths(
            ideal: subviews.map { $0.sizeThatFits(.unspecified).width },
            ranks: subviews.map { $0[RowDetailRankKey.self] }, width: width, spacing: spacing
        )
        .enumerated().map { index, width in
            width.map { subviews[index].sizeThatFits(ProposedViewSize(width: $0, height: nil)) }
        }
    }

    /// The width of each part, nil for one without room.
    static func widths(ideal: [CGFloat], ranks: [RowDetailRank], width: CGFloat, spacing: CGFloat) -> [CGFloat?] {
        var result = [CGFloat?](repeating: nil, count: ideal.count)
        var room = width
        for index in ideal.indices.sorted(by: { (ranks[$0], $0) < (ranks[$1], $1) }) {
            let fits = ideal[index] <= room + 0.5
            guard fits || (ranks[index] != .fixed && room >= leastWidth) else { continue }
            let used = fits ? ideal[index] : room
            result[index] = used
            room -= used + spacing
        }
        return result
    }
}
