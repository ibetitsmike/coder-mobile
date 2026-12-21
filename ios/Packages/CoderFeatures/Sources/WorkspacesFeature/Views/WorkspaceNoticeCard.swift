import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI

/// A standalone notification on compact, or a row of the shared card on regular.
struct WorkspaceNoticeCard: View {
    let notice: WorkspaceNotice
    let busy: Bool
    let onAction: (WorkspaceNotice.Action) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.shellLayout) private var layout

    private var tint: Color {
        notice.severity == .warning ? CoderColor.warning : CoderColor.contentLink
    }

    var body: some View {
        if layout == .regular {
            if notice.actions.count == 1, !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: CoderMetrics.space12) {
                    message
                    buttons.fixedSize()
                }
            } else {
                stacked
            }
        } else {
            CardIconStack {
                Image(systemName: notice.severity == .warning ? "exclamationmark.triangle" : "info.circle")
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            } content: {
                stacked
            }
            .padding(12)
            .cardChrome(border: tint.opacity(0.5))
            .accessibilityElement(children: .contain)
        }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            Text(verbatim: notice.title)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            switch notice.detail {
            case .text(let text):
                Text(verbatim: text)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .markdown(let source):
                ClampedMarkdown(source: source)
            case nil:
                EmptyView()
            }
            if let footnote = notice.footnote {
                Text(verbatim: footnote)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            message
            if !notice.actions.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: CoderMetrics.space8) { buttons }
                    VStack(alignment: .leading, spacing: CoderMetrics.space8) { buttons }
                }
            }
        }
    }

    private var buttons: some View {
        ForEach(Array(notice.actions.enumerated()), id: \.offset) { index, action in
            button(action, primary: index == 0)
        }
    }

    @ViewBuilder
    private func button(_ action: WorkspaceNotice.Action, primary: Bool) -> some View {
        let (title, systemImage) = switch action {
        case .update: (L10n.string("notice.action.update"), "arrow.up.circle")
        case .restart: (L10n.string("notice.action.restart"), "arrow.clockwise")
        case .activate: (L10n.string("notice.action.activate"), "bolt")
        case .troubleshooting: (L10n.string("notice.action.troubleshooting"), "arrow.up.right.square")
        }
        // At accessibility sizes the symbol beside the title split
        // "Troubleshooting" over three lines. Every title is one word, so
        // there it stands alone and shrinks a little rather than hyphenate.
        let label = Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Label(title, systemImage: systemImage).labelStyle(.titleAndIcon)
            }
        }
        if layout == .regular {
            Button(title) { onAction(action) }
                .buttonStyle(DetailActionStyle(prominent: action == .activate, height: CoderMetrics.touchTarget))
                .disabled(busy && action.command != nil)
                .hoverEffect(.highlight)
        } else if primary {
            Button { onAction(action) } label: { label }
                .primaryActionStyle(controlSize: .regular)
        } else {
            Button { onAction(action) } label: { label }
                .secondaryActionStyle(controlSize: .regular)
        }
    }
}

/// A template's Markdown message, clamped to about three lines on a phone
/// with More and Less when it runs longer.
private struct ClampedMarkdown: View {
    let source: String
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var clampHeight: CGFloat = 3 * 15 * 1.4

    private static let style = MarkdownStyle(size: 15, lineHeight: 1.4, color: CoderColor.contentSecondary)

    private var overflows: Bool { fullHeight > clampHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            MarkdownView(source, style: Self.style)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                .frame(maxHeight: expanded || !overflows ? nil : clampHeight, alignment: .top)
                .clipped()
            if overflows {
                Button(L10n.string(expanded ? "notice.less" : "notice.more")) {
                    withAnimation(.snappy) { expanded.toggle() }
                }
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentLink)
                .buttonStyle(.plain)
            }
        }
    }
}
