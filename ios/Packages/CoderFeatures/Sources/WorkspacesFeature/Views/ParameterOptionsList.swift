import CoderModels
import DesignKit
import SwiftUI

/// The options of a multi-select field with more than ten choices.
struct ParameterOptionsList: View {
    let row: ParameterForm.Row
    let form: ParameterForm
    let options: [PreviewParameterOption]

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                let matches = options.filter {
                    search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                }
                if matches.isEmpty {
                    ContentUnavailableView {
                        Text(L10n.string("parameters.noResults"))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(matches, id: \.value.value) { option in
                        let selected = ParameterForm.listValues(form.value(row.name)).contains(option.value.value)
                        Button {
                            form.toggleOption(option.value.value, for: row.name)
                        } label: {
                            HStack(spacing: CoderMetrics.space8) {
                                Text(verbatim: option.name)
                                    .foregroundStyle(CoderColor.contentPrimary)
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(CoderColor.contentPrimary)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .surfaceListRow()
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .searchable(
                text: $search,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: L10n.string("parameters.searchOptions")
            )
            .navigationTitle(row.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("batch.done")) { dismiss() }
                }
            }
        }
    }
}
