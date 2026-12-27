import CoderModels
import DesignKit
import QueryCache
import SwiftUI

/// The web's "Filter agents" menu as a sheet (docs/10 screen 07, docs/06
/// section 4.1). Changes apply at once, as the web menu does not close on select.
struct ChatFilterSheet: View {
    @Bindable var model: AgentsListModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $model.groupBy) {
                        ForEach([ChatListGroupBy.date, .chatStatus], id: \.self) { option in
                            Text(verbatim: option == .date ? L10n.string("filter.group.date") : L10n.string("filter.group.status")).tag(option)
                        }
                    } label: {
                        Text(L10n.string("filter.grouped_by"))
                    }
                    .pickerStyle(.menu)
                }
                Section(L10n.string("filter.pr_status")) {
                    ForEach(ChatListPRStatusFilter.allCases, id: \.self) { status in
                        check(Self.label(status), isOn: model.params.prStatuses.contains(status)) {
                            model.setPRStatus(status, selected: $0)
                        }
                    }
                }
                Section(L10n.string("filter.chat_status")) {
                    ForEach(ChatStatus.filterOrder, id: \.self) { status in
                        check(ChatStatusAppearance(status).label, isOn: model.selectedStatuses.contains(status)) {
                            model.setChatStatus(status, selected: $0)
                        }
                    }
                }
                Section(L10n.string("filter.source")) {
                    ForEach(ChatListSource.allCases, id: \.self) { source in
                        check(Self.label(source), isOn: model.selectedSources.contains(source)) {
                            model.setSource(source, selected: $0)
                        }
                    }
                }
                Section {
                    Toggle(L10n.string("filter.unread"), isOn: Binding(
                        get: { model.params.status == .unread },
                        set: { model.setUnread($0) }
                    ))
                    .toggleStyle(.coderSwitch)
                    Picker(L10n.string("filter.archive_status"), selection: Binding(
                        get: { model.params.archived },
                        set: { model.setArchived($0) }
                    )) {
                        Text(L10n.string("filter.active")).tag(false)
                        Text(L10n.string("filter.archived")).tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Button(L10n.string("filter.reset"), action: model.resetFilters)
                        .disabled(model.filterCount == 0)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// "Filters", "Filter (1)" or "Filters ({n})" (`FilterPopover.tsx:246-251`).
    private var title: String {
        switch model.filterCount {
        case 0: L10n.string("filter.title.none")
        case 1: L10n.string("filter.title.one")
        case let n: L10n.format("filter.title.many", n)
        }
    }

    private func check(_ label: String, isOn: Bool, set: @escaping (Bool) -> Void) -> some View {
        Button { set(!isOn) } label: {
            HStack {
                Text(label).foregroundStyle(CoderColor.contentPrimary)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark").foregroundStyle(CoderColor.contentPrimary)
                }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    static func label(_ status: ChatListPRStatusFilter) -> String {
        switch status {
        case .draft: L10n.string("filter.pr.draft")
        case .open: L10n.string("filter.pr.open")
        case .merged: L10n.string("filter.pr.merged")
        case .closed: L10n.string("filter.pr.closed")
        case .none: L10n.string("filter.pr.none")
        }
    }

    static func label(_ source: ChatListSource) -> String {
        switch source {
        case .createdByMe: L10n.string("filter.source.created_by_me")
        case .sharedWithMe: L10n.string("filter.source.shared_with_me")
        }
    }
}

/// The segmented control: All, Unread, Open PR, Working (docs/12 D8).
struct QuickFilterBar: View {
    let selection: ChatQuickFilter?
    let hasUnread: Bool
    let onSelect: (ChatQuickFilter) -> Void
    @Environment(\.shellLayout) private var layoutMode

    var body: some View {
        ViewThatFits(in: .horizontal) {
            segments(equalWidth: true)
            ScrollView(.horizontal, showsIndicators: false) {
                segments(equalWidth: false)
            }
            .clipShape(Capsule())
        }
        .padding(.horizontal, layoutMode == .regular ? 2 : 3)
        .padding(.vertical, layoutMode == .regular ? 0 : 3)
        .background {
            Capsule().fill(CoderColor.surfaceTertiary)
                .padding(.vertical, layoutMode == .regular ? 4 : 0)
        }
        .padding(.top, layoutMode == .regular ? 0 : CoderMetrics.space8)
    }

    private func segments(equalWidth: Bool) -> some View {
        let inset: CGFloat = layoutMode == .regular ? 4 : (equalWidth ? 0 : CoderMetrics.space12)
        let layout = equalWidth ? AnyLayout(EqualWidthRow(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            ForEach(ChatQuickFilter.allCases, id: \.self) { filter in
                let isOn = filter == selection
                Button { onSelect(filter) } label: {
                    HStack(spacing: 6) {
                        Text(Self.label(filter))
                            .lineLimit(1)
                            .fixedSize()
                        if filter == .unread, hasUnread {
                            Circle().fill(CoderColor.contentLink).frame(width: 8, height: 8).accessibilityHidden(true)
                        }
                    }
                    .coderTextStyle(.rowTitle, size: layoutMode == .regular ? 13 : 14)
                    .foregroundStyle(isOn ? CoderColor.contentInvert : CoderColor.contentSecondary)
                    .padding(.horizontal, inset)
                    .frame(minWidth: layoutMode == .regular ? CoderMetrics.touchTarget : nil, maxWidth: equalWidth ? .infinity : nil, minHeight: layoutMode == .regular ? 32 : 36)
                    .background(isOn ? CoderColor.surfaceInvertPrimary : Color.clear, in: Capsule())
                    .padding(.vertical, layoutMode == .regular ? 6 : 0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    static func label(_ filter: ChatQuickFilter) -> String {
        switch filter {
        case .all: L10n.string("quick.all")
        case .unread: L10n.string("quick.unread")
        case .openPR: L10n.string("quick.open_pr")
        case .working: L10n.string("quick.working")
        }
    }
}

/// Children side by side in equal widths. Its ideal width is the widest
/// child's times the count, so `ViewThatFits` passes it over as soon as one
/// label would not fit its share.
private struct EqualWidthRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let gaps = spacing * CGFloat(max(subviews.count - 1, 0))
        let ideal = (sizes.map(\.width).max() ?? 0) * CGFloat(subviews.count) + gaps
        return CGSize(width: proposal.width ?? ideal, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let gaps = spacing * CGFloat(subviews.count - 1)
        let width = (bounds.width - gaps) / CGFloat(subviews.count)
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index) * (width + spacing)
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}
