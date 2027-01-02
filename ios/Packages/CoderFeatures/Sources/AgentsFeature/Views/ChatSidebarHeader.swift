import DesignKit
import SwiftUI

struct ChatSidebarHeader: View {
    let model: AgentsListModel
    let search: ChatSearchModel
    let searchFocus: FocusState<Bool>.Binding
    @Binding var showsSearch: Bool
    /// Set while "Change order" is on, which only this can end.
    let onDoneReordering: (() -> Void)?
    let focusFirstRow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let onDoneReordering {
                HStack {
                    Text(L10n.string("actions.changeOrder"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button(role: .confirm, action: onDoneReordering) {
                        // The prominent style draws the role's own check
                        // white on the app's white tint.
                        Label(L10n.string("actions.changeOrder.done"), systemImage: "checkmark")
                            .labelStyle(.iconOnly)
                            .foregroundStyle(CoderColor.contentInvert)
                    }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                }
                .frame(minHeight: CoderMetrics.touchTarget)
                .padding(.horizontal, CoderMetrics.space16)
                .padding(.vertical, CoderMetrics.space8)
            } else {
                SidebarTitleRow(
                    L10n.string("chats.title"),
                    search: .init(label: L10n.string("agents.search"), open: toggleSearch),
                    filter: .init(
                        label: L10n.string("agents.filter"), isActive: model.filterCount > 0,
                        value: model.filterCount > 0 ? "\(model.filterCount)" : ""
                    ) { model.isFilterPresented = true }
                )
            }
            if showsSearch || !search.freeText.isEmpty {
                searchField
                    .padding(.horizontal, CoderMetrics.space16)
                    .padding(.bottom, CoderMetrics.space8)
                    .modifier(ReorderDimmed(isOn: onDoneReordering != nil))
            }
        }
    }

    private func toggleSearch() {
        let shows = !(showsSearch || !search.freeText.isEmpty)
        withAnimation { showsSearch = shows }
        if shows { searchFocus.wrappedValue = true } else { search.setSidebarText("") }
    }

    private var searchField: some View {
        PageSearchField(
            L10n.string("agents.search"), clearLabel: L10n.string("agents.clearSearch"),
            text: Binding(get: { search.freeText }, set: search.setSidebarText),
            isFocused: searchFocus, onSubmit: focusFirstRow, onClear: { search.setSidebarText("") }
        )
        .tint(CoderColor.contentLink)
        .onKeyPress(.downArrow) { focusFirstRow(); return .handled }
        .onKeyPress(.escape) { searchFocus.wrappedValue = false; return .handled }
    }
}
