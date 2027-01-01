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
