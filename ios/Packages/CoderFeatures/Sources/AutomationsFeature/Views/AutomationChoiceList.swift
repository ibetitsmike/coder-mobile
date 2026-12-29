import DesignKit
import SwiftUI

struct AutomationChoiceItem: Identifiable, Hashable {
    let id: String
    let title: String
}

struct AutomationChoiceList: View {
    let title: String
    let items: [AutomationChoiceItem]
    let selectedID: String?
    let noneTitle: String?
    let prompt: String
    let onSelect: (String?) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let matches = items.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
        let noneMatches = noneTitle.map {
            query.isEmpty || $0.localizedCaseInsensitiveContains(query)
        } ?? false
        return List {
            if let noneTitle, noneMatches {
                choiceRow(title: noneTitle, selected: selectedID == nil) {
                    onSelect(nil)
                    dismiss()
                }
            }
            ForEach(matches) { item in
                choiceRow(title: item.title, selected: item.id == selectedID) {
                    onSelect(item.id)
                    dismiss()
                }
            }
            if matches.isEmpty, !noneMatches {
                Text(L10n.string("form.noResults"))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .surfaceListRow()
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: prompt
        )
    }

    private func choiceRow(
        title: String, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(verbatim: title)
                    .foregroundStyle(CoderColor.contentPrimary)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(CoderColor.contentLink)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .surfaceListRow()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
