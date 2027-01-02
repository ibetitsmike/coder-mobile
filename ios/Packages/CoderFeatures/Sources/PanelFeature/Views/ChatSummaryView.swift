import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI

/// Overview in the phone's sheet. It shares with the regular layout's card the web's
/// summary, cost and attachment observers (`AP/components/ChatSummary.tsx`).
public struct ChatSummaryView: View {
    @Bindable var model: ChatSummaryModel
    let attachments: AnyView?
    let inspector: InspectorOverview?
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks
    @State private var findsPage = true

    public init(model: ChatSummaryModel, attachments: AnyView? = nil) {
        self.init(model: model, attachments: attachments, inspector: nil)
    }

    init(model: ChatSummaryModel, attachments: AnyView?, inspector: InspectorOverview?) {
        self.inspector = inspector
        _model = Bindable(model)
        self.attachments = attachments
    }

    public var body: some View {
        ScrollViewReader { scroll in
            List {
#if DEBUG
            let _ = StreamPerfSpans.count("body.ChatSummary")
#endif
                if model.chat != nil {
                    summaryRow
                    detailRows
                    if model.isSubagent, case .value = model.cost {
                        noteRow
                    }
                }
                if let inspector {
                    inspector.id(inspector.panel.chatID)
                } else if let attachments {
                    Section {
                        attachments
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            // After a fold the open page is a section, which the list knows only once it has laid out its rows.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, _ in
                if findsPage, let page = inspector?.panel.overviewPage { scroll.scrollTo(page, anchor: .top) }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { findsPage = false }
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                findsPage = false
            }
        }
        .modifier(OverviewLoading(model: model, conversation: inspector?.conversation, usesPreferences: inspector != nil))
    }

    private var summaryRow: some View {
        Section {
            ChatSummaryText(model: model, conversation: inspector?.conversation, links: inspector != nil && showsDeploymentLinks)
                .surfaceListRow()
        }
    }

    @ViewBuilder
    private var detailRows: some View {
        Section {
            if let createdAt = model.createdAt {
                detailRow(label: L10n.string("summary.created")) {
                    Text(createdAt, format: .dateTime.year().month(.abbreviated).day())
                }
            }
            if let updatedAt = model.updatedAt {
                detailRow(label: L10n.string("summary.updated")) {
                    Text(updatedAt, format: .dateTime.year().month(.abbreviated).day())
                }
            }
            if model.cost != .hidden {
                detailRow(label: L10n.string("summary.cost")) {
                    ChatCostText(cost: model.cost)
                }
            }
        }
    }

    private func detailRow(label: String, @ViewBuilder value: () -> some View) -> some View {
        StackingRow(fills: true) {
            Text(label)
                .coderTextStyle(.meta)
                .foregroundStyle(CoderColor.contentSecondary)
        } trailing: {
            value()
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentPrimary)
        }
        .surfaceListRow()
    }

    private var noteRow: some View {
        Section {
            Text(L10n.string("summary.subagentCostNote"))
                .coderTextStyle(.meta)
                .italic()
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surfaceListRow()
        }
    }
}

/// The requests behind Overview, in both layouts.
struct OverviewLoading: ViewModifier {
    let model: ChatSummaryModel
    let conversation: (any ChatOverviewConversation)?
    let usesPreferences: Bool
    @Environment(\.agentPreferences) private var preferences

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if usesPreferences, let preferences {
                    CoderToastOverlay(toast: Binding(get: { preferences.overviewToast }, set: { preferences.overviewToast = $0 }))
                }
            }
            .onAppear { if usesPreferences { preferences?.loadIfNeeded() } }
            .task(id: conversation?.earlierAttachmentsKey) { await conversation?.loadEarlierAttachments() }
            .task { await model.observeEntitlements() }
            .task(id: model.observedCostTreeID) { await model.observeCost() }
    }
}

struct ChatCostText: View {
    let cost: ChatSummaryModel.CostState

    var body: some View {
        switch cost {
        case .hidden:
            EmptyView()
        case .loading:
            ProgressView().accessibilityLabel(Text(L10n.string("summary.cost.loading")))
        case .unavailable:
            Text(L10n.string("summary.cost.unavailable"))
                .foregroundStyle(CoderColor.contentSecondary)
        case .value(let total, let note):
            ChatCostValue(total: total, note: note)
        case .none:
            Text(L10n.string("summary.cost.none"))
        }
    }
}

/// The chat's summary, or why there is none yet.
struct ChatSummaryText: View {
    let model: ChatSummaryModel
    let conversation: (any ChatOverviewConversation)?
    let links: Bool

    var body: some View {
        Group {
            if let summary = model.summaryText {
                MarkdownView(blocks: links ? parseMarkdown(summary) : ChatSummaryView.summaryBlocks(summary), style: Self.style)
                    .environment(\.markdownRepository, links ? conversation?.overviewRepository : nil)
            } else {
                Text(model.emptySummaryText)
                    .coderTextStyle(.body)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let style = MarkdownStyle(size: 14, lineHeight: 24.0 / 14, color: CoderColor.contentPrimary)
}

extension ChatSummaryView {
    /// A summary describes the chat rather than linking out of it, so links
    /// render as their text (`ChatSummary.tsx` maps `a` to its children).
    static func summaryBlocks(_ source: String) -> [MarkdownBlock] {
        #if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("summary.parse", span) }
        #endif
        return parseMarkdown(source).map(unlinked)
    }

    private static func unlinked(_ block: MarkdownBlock) -> MarkdownBlock {
        switch block {
        case .paragraph(let inlines): .paragraph(inlines.flatMap(unlinked))
        case .heading(let level, let inlines): .heading(level: level, inlines.flatMap(unlinked))
        case .list(let ordered, let start, let items):
            .list(ordered: ordered, start: start, items: items.map {
                MarkdownListItem(checkbox: $0.checkbox, number: $0.number, blocks: $0.blocks.map(unlinked))
            })
        case .quote(let blocks): .quote(blocks.map(unlinked))
        case .code, .table, .thematicBreak: block
        }
    }

    private static func unlinked(_ inline: MarkdownInline) -> [MarkdownInline] {
        switch inline {
        case .link(_, let children): children.flatMap(unlinked)
        case .emphasis(let children): [.emphasis(children.flatMap(unlinked))]
        case .strong(let children): [.strong(children.flatMap(unlinked))]
        case .strikethrough(let children): [.strikethrough(children.flatMap(unlinked))]
        case .text, .code, .image, .lineBreak: [inline]
        }
    }
}
