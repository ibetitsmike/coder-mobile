import DesignKit
import SwiftUI

/// Where a composer control sits in `ComposerRowLayout`.
enum ComposerSlot: LayoutValueKey {
    case leading, text, trailing
    static let defaultValue = ComposerSlot.trailing
}

/// How far a control gives up width when the row is short of it, as the
/// model chip does for a long model name.
struct ComposerShrinkLimits: Equatable {
    /// What it keeps while the text field can still give way.
    var floor: CGFloat
    /// What it keeps when nothing else can.
    var minimum: CGFloat
    /// The most it takes on one row.
    var maximum: CGFloat = ComposerRowWidths.maxShrinkingWidth
}

/// The limits of the part that truncates. The layout adds what the control
/// keeps at no width (padding, the effort, the chevron).
enum ComposerShrinks: LayoutValueKey {
    static let defaultValue: ComposerShrinkLimits? = nil
}

/// A leading control that moves under the row when the controls do not
/// fit even with the model chip at its minimum, last first, at
/// accessibility sizes (composer brief SPEC 10).
enum ComposerWraps: LayoutValueKey {
    static let defaultValue = false
}

/// A control that shows only while every control that shrinks keeps its
/// natural width; otherwise it is left off the row, proposed no width.
/// It neither shrinks nor wraps (DECISIONS D92).
enum ComposerDrops: LayoutValueKey {
    static let defaultValue = false
}

/// A control whose `ViewThatFits` offers narrower forms. They are taken
/// once the controls that shrink are at their minimum and before any
/// control wraps.
enum ComposerNarrows: LayoutValueKey {
    static let defaultValue = false
}

/// The widths of the composer row's controls and text field (pure, so the
/// rules are tested without a view). Only the model chip shrinks (composer
/// brief SPEC 3). On one row it never grows past `maxShrinkingWidth`, and
/// when the row is short it narrows to its floor, then the text field gets
/// less than `preferredTextWidth`, and only then does the chip go below its
/// floor, down to its minimum. On two rows the controls that wrap move,
/// last first, to rows under it while the chip at its minimum still does
/// not fit, after the controls that narrow have taken their narrower forms.
/// Before any of that, the controls that drop leave.
struct ComposerRowWidths: Equatable {
    struct Item: Equatable {
        var width: CGFloat
        var shrinks: ComposerShrinkLimits?
        var wraps = false
        var drops = false
        /// The narrower forms the control offers, widest first.
        var narrowerWidths: [CGFloat] = []
    }

    var leading: [CGFloat]
    var trailing: [CGFloat]
    /// Leading controls moved under the row, in order, packed into rows
    /// of their own.
    var wrapped: [[CGFloat]] = []
    var text: CGFloat
    /// The controls that drop are off the row, and absent from `leading`
    /// and `trailing`.
    var drops = false

    var trailingBelow = false
    var wraps: Bool { trailingBelow || !wrapped.isEmpty }

    static let spacing: CGFloat = ComposerMetrics.spacing
    static let preferredTextWidth: CGFloat = 200
    static let maxShrinkingWidth: CGFloat = 220

    static func span(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0))
    }

    static func resolve(
        total: CGFloat, isOneRow: Bool, hasText: Bool, leading: [Item], trailing: [Item], wrapsTrailing: Bool = false
    ) -> ComposerRowWidths {
        // The controls that drop give way before the shrinking ones go below
        // their natural width.
        if (leading + trailing).contains(where: \.drops) {
            let all = fit(total: total, isOneRow: isOneRow, hasText: hasText, leading: leading, trailing: trailing)
            let natural = (leading + trailing).map { naturalWidth($0, isOneRow: isOneRow) }
            let keepsNatural = zip(natural, all.widths.leading + all.widths.trailing).allSatisfy { $0 - $1 < 0.5 }
            if !all.overflows, keepsNatural { return all.widths }
            var widths = resolve(
                total: total, isOneRow: isOneRow, hasText: hasText,
                leading: leading.filter { !$0.drops }, trailing: trailing.filter { !$0.drops }, wrapsTrailing: wrapsTrailing
            )
            widths.drops = true
            return widths
        }
        var (widths, overflows) = fit(total: total, isOneRow: isOneRow, hasText: hasText, leading: leading, trailing: trailing)
        let forms = (leading + trailing).map(\.narrowerWidths.count).max() ?? 0
        for form in 0..<forms where overflows {
            func narrowed(_ items: [Item]) -> [Item] {
                items.map { item in
                    guard let width = item.narrowerWidths.prefix(form + 1).last else { return item }
                    var item = item
                    item.width = width
                    return item
                }
            }
            let narrow = fit(total: total, isOneRow: isOneRow, hasText: hasText, leading: narrowed(leading), trailing: narrowed(trailing))
            if !narrow.overflows { return narrow.widths }
        }
        guard !isOneRow else { return widths }
        // In New chat, keep MCPs beside the model and move the actions as a group.
        if overflows, wrapsTrailing, !trailing.isEmpty {
            var stacked = resolve(total: total, isOneRow: false, hasText: hasText, leading: leading, trailing: [])
            stacked.trailing = widths.trailing
            stacked.trailingBelow = true
            return stacked
        }
        // Wrap the last wrapping control first, until the row fits.
        var kept = leading
        var moved: [Item] = []
        while overflows, let index = kept.lastIndex(where: \.wraps) {
            moved.insert(kept.remove(at: index), at: 0)
            (widths, overflows) = fit(total: total, isOneRow: false, hasText: hasText, leading: kept, trailing: trailing)
        }
        widths.wrapped = pack(moved, total: total)
        return widths
    }

    /// Fills rows in order; a control alone on a row narrower than itself
    /// gets the row's width, which only the model chip ever needs.
    private static func pack(_ items: [Item], total: CGFloat) -> [[CGFloat]] {
        var rows: [[CGFloat]] = []
        for item in items {
            let width = min(item.width, total)
            if let last = rows.last, span(last + [width]) <= total + 0.5 {
                rows[rows.count - 1].append(width)
            } else {
                rows.append([width])
            }
        }
        return rows
    }

    /// The width before the row is short of any: on one row a shrinking
    /// control is capped at its maximum.
    private static func naturalWidth(_ item: Item, isOneRow: Bool) -> CGFloat {
        guard let shrinks = item.shrinks, isOneRow else { return item.width }
        return min(item.width, shrinks.maximum)
    }

    private static func fit(total: CGFloat, isOneRow: Bool, hasText: Bool, leading: [Item], trailing: [Item]) -> (widths: ComposerRowWidths, overflows: Bool) {
        let items = [leading, trailing]
        var widths = items.map { group in group.map { naturalWidth($0, isOneRow: isOneRow) } }
        func needed(text: CGFloat) -> CGFloat {
            let groups = widths.filter { !$0.isEmpty }
            let controls = groups.reduce(0) { $0 + span($1) }
            if isOneRow { return controls + spacing * CGFloat(groups.count) + text }
            return controls + (groups.count == 2 ? spacing : 0)
        }
        func shrink(to limit: KeyPath<ComposerShrinkLimits, CGFloat>, text: CGFloat) {
            for group in widths.indices {
                for index in widths[group].indices {
                    guard let limits = items[group][index].shrinks else { continue }
                    let overflow = needed(text: text) - total
                    guard overflow > 0 else { return }
                    widths[group][index] -= min(overflow, max(widths[group][index] - limits[keyPath: limit], 0))
                }
            }
        }
        shrink(to: \.floor, text: hasText ? preferredTextWidth : 0)
        shrink(to: \.minimum, text: 0)
        let groups = widths.filter { !$0.isEmpty }
        let text = isOneRow ? max(total - groups.reduce(0) { $0 + span($1) } - spacing * CGFloat(groups.count), 0) : total
        return (ComposerRowWidths(leading: widths[0], trailing: widths[1], text: text), needed(text: 0) > total + 0.5)
    }
}

/// The composer's controls around one text field, either on one row or with
/// the text above them. One layout for both keeps the field, and its focus,
/// when a fold changes the width.
struct ComposerRowLayout: Layout {
    let isOneRow: Bool
    var spacing: CGFloat = ComposerRowWidths.spacing
    var rowSpacing: CGFloat = ComposerMetrics.rowSpacing
    /// Under the text the controls start this far left of it, so the plus
    /// button sits as close to the card's edge as on one row.
    var controlsOutset: CGFloat = 8
    var wrapsTrailing = false

    private struct Parts {
        var leading: [LayoutSubview] = []
        var text: LayoutSubview?
        var trailing: [LayoutSubview] = []

        /// The parts without the controls that drop, and those controls.
        func dropping(_ drops: Bool) -> (shown: Parts, dropped: [LayoutSubview]) {
            guard drops else { return (self, []) }
            var shown = self
            shown.leading = leading.filter { !$0[ComposerDrops.self] }
            shown.trailing = trailing.filter { !$0[ComposerDrops.self] }
            return (shown, (leading + trailing).filter { $0[ComposerDrops.self] })
        }
    }

    private func parts(_ subviews: Subviews) -> Parts {
        var parts = Parts()
        for subview in subviews {
            switch subview[ComposerSlot.self] {
            case .leading: parts.leading.append(subview)
            case .text: parts.text = subview
            case .trailing: parts.trailing.append(subview)
            }
        }
        return parts
    }

    private func controlsHeight(_ views: [LayoutSubview]) -> CGFloat {
        views.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    }

    /// A wrapped row's height at the widths it gets: a model name that
    /// takes two lines there is taller than at its own width.
    private func controlsHeight(_ views: [LayoutSubview], widths: [CGFloat]) -> CGFloat {
        zip(views, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
    }

    private func items(_ views: [LayoutSubview]) -> [ComposerRowWidths.Item] {
        views.map { view in
            let shrinks = view[ComposerShrinks.self].map { name in
                let kept = view.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width
                return ComposerShrinkLimits(floor: kept + name.floor, minimum: kept + name.minimum, maximum: kept + name.maximum)
            }
            let width = view.sizeThatFits(.unspecified).width
            return ComposerRowWidths.Item(
                width: width, shrinks: shrinks, wraps: view[ComposerWraps.self], drops: view[ComposerDrops.self],
                narrowerWidths: view[ComposerNarrows.self] ? narrowerWidths(view, than: width) : []
            )
        }
    }

    /// The widths a `ViewThatFits` takes as it is offered less and less.
    private func narrowerWidths(_ view: LayoutSubview, than width: CGFloat) -> [CGFloat] {
        var widths: [CGFloat] = []
        var last = width
        while last > 1 {
            let next = view.sizeThatFits(ProposedViewSize(width: last - 1, height: nil)).width
            guard next < last, next > 0 else { break }
            widths.append(next)
            last = next
        }
        return widths
    }

    private var outset: CGFloat { isOneRow ? 0 : controlsOutset }

    private func widths(_ parts: Parts, total: CGFloat) -> ComposerRowWidths {
        ComposerRowWidths.resolve(
            total: total + outset, isOneRow: isOneRow, hasText: parts.text != nil,
            leading: items(parts.leading), trailing: items(parts.trailing), wrapsTrailing: wrapsTrailing
        )
    }

    /// The leading controls on the row and the `count` wrapped under it,
    /// the last wrapping ones, as `ComposerRowWidths` moves them.
    private func split(_ leading: [LayoutSubview], count: Int) -> (row: [LayoutSubview], wrapped: [LayoutSubview]) {
        let wrapping = leading.indices.filter { leading[$0][ComposerWraps.self] }.suffix(count)
        return (
            leading.indices.filter { !wrapping.contains($0) }.map { leading[$0] },
            wrapping.map { leading[$0] }
        )
    }

    /// The wrapped views grouped as `ComposerRowWidths` packed them.
    private func wrappedRows(_ views: [LayoutSubview], widths: [[CGFloat]]) -> [[LayoutSubview]] {
        var rest = views[...]
        return widths.map { row in
            let views = Array(rest.prefix(row.count))
            rest = rest.dropFirst(row.count)
            return views
        }
    }

    /// A wrapped workspace can share the last row with the actions.
    private func trailingSpace(_ widths: ComposerRowWidths, parts: Parts, rows: [[LayoutSubview]], total: CGFloat) -> CGFloat {
        guard widths.trailingBelow else { return 0 }
        let height = controlsHeight(parts.trailing)
        if let last = widths.wrapped.last, let views = rows.last,
           ComposerRowWidths.span(last + widths.trailing) <= total + outset {
            return max(0, height - controlsHeight(views, widths: last))
        }
        return rowSpacing + height
    }

    /// Every measurement, shared by sizing and placement so they agree.
    private struct Arrangement {
        var widths: ComposerRowWidths
        var parts: Parts
        var dropped: [LayoutSubview]
        /// The leading controls beside the actions.
        var row: [LayoutSubview]
        var wrapped: [(views: [LayoutSubview], widths: [CGFloat], height: CGFloat)]
        var textSize: CGSize
        var controlsHeight: CGFloat
        var trailingSpace: CGFloat

        func wrappedHeight(spacing: CGFloat) -> CGFloat { wrapped.reduce(0) { $0 + spacing + $1.height } }
    }

    private func arrange(_ subviews: Subviews, total: CGFloat) -> Arrangement {
        let all = parts(subviews)
        let widths = widths(all, total: total)
        let (parts, dropped) = all.dropping(widths.drops)
        let (row, wrapped) = split(parts.leading, count: widths.wrapped.joined().count)
        let rows = wrappedRows(wrapped, widths: widths.wrapped)
        return Arrangement(
            widths: widths, parts: parts, dropped: dropped, row: row,
            wrapped: zip(rows, widths.wrapped).map { ($0, $1, controlsHeight($0, widths: $1)) },
            textSize: parts.text?.sizeThatFits(ProposedViewSize(width: isOneRow ? widths.text : total, height: nil)) ?? .zero,
            controlsHeight: controlsHeight(widths.trailingBelow ? row : row + parts.trailing),
            trailingSpace: trailingSpace(widths, parts: parts, rows: rows, total: total)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let total = proposal.width ?? 360
        let arrangement = arrange(subviews, total: total)
        let textRow = arrangement.parts.text == nil ? 0 : arrangement.textSize.height + rowSpacing
        let height = isOneRow
            ? max(arrangement.textSize.height, arrangement.controlsHeight)
            : textRow + arrangement.controlsHeight + arrangement.wrappedHeight(spacing: rowSpacing)
        return CGSize(width: total, height: height + arrangement.trailingSpace)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, total: bounds.width)
        let (widths, parts, textSize, controls) = (arrangement.widths, arrangement.parts, arrangement.textSize, arrangement.controlsHeight)
        // With no width the control shows nothing (`ComposerDrops`).
        for view in arrangement.dropped {
            view.place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
        }

        // Controls share one row under the text, or around it centred while
        // it is a single line; wrapped controls go on a row below.
        let rowMinY = bounds.maxY - controls - arrangement.wrappedHeight(spacing: rowSpacing) - arrangement.trailingSpace
        func placeRow(_ views: [LayoutSubview], widths: [CGFloat], from startX: CGFloat, minY: CGFloat, height rowHeight: CGFloat) {
            var x = startX
            for (view, width) in zip(views, widths) {
                let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                view.place(at: CGPoint(x: x, y: minY + (rowHeight - size.height) / 2), proposal: ProposedViewSize(width: width, height: size.height))
                // A truncated name can come out narrower than offered.
                x += min(size.width, width) + spacing
            }
        }
        let leadingX = bounds.minX - outset
        placeRow(arrangement.row, widths: widths.leading, from: leadingX, minY: rowMinY, height: controls)
        let actionsHeight = widths.trailingBelow ? controlsHeight(parts.trailing) : controls
        placeRow(parts.trailing, widths: widths.trailing, from: bounds.maxX - ComposerRowWidths.span(widths.trailing),
                 minY: widths.trailingBelow ? bounds.maxY - actionsHeight : rowMinY, height: actionsHeight)
        var wrappedY = rowMinY + controls
        for (views, rowWidths, height) in arrangement.wrapped {
            placeRow(views, widths: rowWidths, from: leadingX, minY: wrappedY + rowSpacing, height: height)
            wrappedY += rowSpacing + height
        }

        guard let text = parts.text else { return }
        if isOneRow {
            let leadingSpan = ComposerRowWidths.span(widths.leading)
            let leadingWidth = leadingSpan > 0 ? leadingSpan + spacing : 0
            let y = textSize.height < controls ? rowMinY + (controls - textSize.height) / 2 : bounds.minY
            text.place(at: CGPoint(x: bounds.minX + leadingWidth, y: y), proposal: ProposedViewSize(width: widths.text, height: textSize.height))
        } else {
            text.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: textSize.height))
        }
    }
}
