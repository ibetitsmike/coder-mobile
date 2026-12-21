import DesignKit
import SwiftUI

/// `MarkdownImage` (`ChatElements/MarkdownImage.tsx:14-58`): deployment and
/// `data:` images load at once; others show a placeholder whose Load button
/// asks first; sources that are never safe stay a placeholder.
struct MarkdownImageView: View {
    let alt: String
    let source: String
    @Environment(\.markdownImages) private var store
    @Environment(\.markdownImageScope) private var scope
    @Environment(\.markdownPortForward) private var portForward
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Consent goes to the host the image loads from.
        let source = portForward?.host?.rewritingLocalhost(self.source) ?? self.source
        let resolved = MarkdownImageSource(source, deployment: store?.deployment)
        switch resolved {
        case .none:
            EmptyView()
        case .blocked:
            ImageChip { Image(systemName: "photo") } label: { DotBreakingText(imagePlaceholder(alt: alt, source: resolved), breaks: dynamicTypeSize.isAccessibilitySize) }
        case .external(_, let host):
            if let store, store.isConsented(scope: scope, source: source) {
                loaded(resolved, store: store)
            } else if let store {
                Button {
                    store.consent(scope: scope, source: source)
                } label: {
                    ImageChip { Image(systemName: "photo") } label: {
                        DotBreakingText(imagePlaceholder(alt: alt, source: resolved), breaks: dynamicTypeSize.isAccessibilitySize)
                    } trailing: {
                        Text("markdown.image.load", bundle: .module)
                            .fontWeight(.medium)
                            .foregroundStyle(CoderColor.contentLink)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(format: String(localized: "markdown.image.loadLabel", bundle: .module), host)))
            } else {
                ImageChip { Image(systemName: "photo") } label: { DotBreakingText(imagePlaceholder(alt: alt, source: resolved), breaks: dynamicTypeSize.isAccessibilitySize) }
            }
        case .deployment, .inline:
            if let store {
                loaded(resolved, store: store)
            } else {
                ImageChip { Image(systemName: "photo") } label: { Text(verbatim: alt) }
            }
        }
    }

    @ViewBuilder
    private func loaded(_ resolved: MarkdownImageSource, store: MarkdownImageStore) -> some View {
        Group {
            switch store.phase(resolved) {
            case .loaded(let image):
                (alt.isEmpty ? Image(decorative: image.image, scale: 1) : Image(image.image, scale: 1, label: Text(verbatim: alt)))
                    .resizable()
                    .aspectRatio(image.size, contentMode: .fit)
                    .frame(maxWidth: image.size.width)
            case .failed:
                ImageChip { Image(systemName: "photo.badge.exclamationmark") } label: { Text(verbatim: alt) }
                    .accessibilityHidden(alt.isEmpty)
            case .loading, nil:
                ImageChip { ProgressView().controlSize(.mini) } label: { Text(verbatim: alt) }
                    .accessibilityHidden(alt.isEmpty)
            }
        }
        .task(id: resolved) { await store.load(resolved) }
    }
}

/// The placeholder's text (`MarkdownImage.tsx:35, 53-55`).
func imagePlaceholder(alt: String, source: MarkdownImageSource) -> String {
    switch source {
    case .external(_, let host):
        alt.isEmpty
            ? String(format: String(localized: "markdown.image.external", bundle: .module), host)
            : String(format: String(localized: "markdown.image.external.alt", bundle: .module), alt, host)
    case .blocked:
        alt.isEmpty
            ? String(localized: "markdown.image.blocked", bundle: .module)
            : String(format: String(localized: "markdown.image.blocked.alt", bundle: .module), alt)
    case .none, .deployment, .inline:
        alt
    }
}

/// The web's placeholder chip: an icon, the text, and an optional trailing
/// action, in a bordered secondary surface.
private struct ImageChip<Icon: View, Label: View, Trailing: View>: View {
    @ViewBuilder var icon: Icon
    @ViewBuilder var label: Label
    @ViewBuilder var trailing: Trailing
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 12
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder icon: () -> Icon, @ViewBuilder label: () -> Label, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.icon = icon()
        self.label = label()
        self.trailing = trailing()
    }

    var body: some View {
        // The web truncates on one line; large text would hide the host, so
        // it wraps and the action moves below.
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            HStack(spacing: 6) {
                icon
                    .font(.system(size: size))
                    .accessibilityHidden(true)
                label
                    .lineLimit(isLarge ? nil : 1)
                    .truncationMode(.tail)
            }
            trailing
                .fixedSize()
        }
        // The font scales with Dynamic Type itself; the scaled `size` here
        // scaled the text twice, to about three times the body at AX5.
        .font(CoderTextStyle.body.font(size: 12))
        .foregroundStyle(CoderColor.contentSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CoderColor.border))
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Images side by side, wrapping onto new lines as inline images do.
struct ImageRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, used) } ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in row.items {
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var items: [(Int, CGSize)] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if !current.items.isEmpty, needed > width {
                let y = current.y + current.height + spacing
                rows.append(current)
                current = Row(y: y)
            }
            current.width = current.items.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.items.append((index, size))
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
