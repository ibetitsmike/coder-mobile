import CoderModels
import DesignKit
import MarkdownKit
import SwiftUI

/// The compact Summary tab and the regular inspector share the web's
/// summary, cost and attachment observers (`AP/components/ChatSummary.tsx`).
public struct ChatSummaryView: View {
    @Bindable var model: ChatSummaryModel
    let attachments: AnyView?
    let inspector: InspectorOverview?
    @Environment(\.agentPreferences) private var preferences
    @Environment(\.showsDeploymentLinks) private var showsDeploymentLinks

    public init(model: ChatSummaryModel, attachments: AnyView? = nil) {
        self.init(model: model, attachments: attachments, inspector: nil)
    }

    init(model: ChatSummaryModel, attachments: AnyView?, inspector: InspectorOverview?) {
        self.inspector = inspector
        _model = Bindable(model)
        self.attachments = attachments
    }

    public var body: some View {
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
        .overlay(alignment: .top) {
            if inspector != nil, let preferences {
                CoderToastOverlay(toast: Binding(get: { preferences.overviewToast }, set: { preferences.overviewToast = $0 }))
            }
        }
        .onAppear { if inspector != nil { preferences?.loadIfNeeded() } }
        .task(id: inspector?.conversation?.earlierAttachmentsKey) {
            await inspector?.conversation?.loadEarlierAttachments()
        }
        .task { await model.observeEntitlements() }
        .task(id: model.observedCostTreeID) { await model.observeCost() }
    }

    private var summaryRow: some View {
        Section {
            if let summary = model.summaryText {
                let links = inspector != nil && showsDeploymentLinks
                let blocks = links ? parseMarkdown(summary) : Self.summaryBlocks(summary)
                MarkdownView(blocks: blocks, style: Self.summaryStyle)
                    .environment(\.markdownRepository, links ? inspector?.conversation?.overviewRepository : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceListRow()
            } else {
                Text(model.emptySummaryText)
                    .coderTextStyle(.body)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceListRow()
            }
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
                    costValue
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

    @ViewBuilder
    private var costValue: some View {
        switch model.cost {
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

    private static let summaryStyle = MarkdownStyle(size: 14, lineHeight: 24.0 / 14, color: CoderColor.contentPrimary)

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