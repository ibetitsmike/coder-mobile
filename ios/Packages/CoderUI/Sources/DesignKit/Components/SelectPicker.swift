import SwiftUI

/// A list row select: the label, then the current value and chevrons, with
/// the options in a `SelectPopover`. It replaces `Picker(.menu)`, whose
/// menu covers the row it opens from. A `note` explains the options under
/// the list.
public struct SelectPicker<Value: Hashable, Label: View>: View {
    @Binding var selection: Value
    let options: [Value]
    let title: (Value) -> String
    let isDisabled: Bool
    let note: String?
    let label: Label
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(
        selection: Binding<Value>,
        options: [Value],
        isDisabled: Bool = false,
        note: String? = nil,
        title: @escaping (Value) -> String,
        @ViewBuilder label: () -> Label
    ) {
        _selection = selection
        self.options = options
        self.title = title
        self.isDisabled = isDisabled
        self.note = note
        self.label = label()
    }

    public var body: some View {
        SelectPopover(
            sections: [SelectSection(id: "options", options: options.indices.map { SelectOption(id: String($0), title: title(options[$0])) })],
            selectedID: options.firstIndex(of: selection).map(String.init),
            isDisabled: isDisabled,
            onSelect: { id in
                if let index = Int(id), options.indices.contains(index) { selection = options[index] }
            }
        ) {
            // Stacked at accessibility sizes, as `Picker(.menu)` does.
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
                : AnyLayout(HStackLayout(spacing: CoderMetrics.space8))
            layout {
                label.layoutPriority(1)
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: CoderMetrics.space8)
                }
                HStack(spacing: CoderMetrics.space8) {
                    SeparatedText(title(selection))
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(isDisabled ? 0.5 : 1)
        } footer: {
            if let note {
                Divider().overlay(CoderColor.border)
                Text(verbatim: note)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(CoderMetrics.space12)
            }
        }
    }
}
