import CoderModels
import DesignKit
import SwiftUI

// The form's fields sit inside padded List rows, so their input boxes draw
// their own fixed-radius border; the screen's zero-inset card rows use
// `cardChrome` and `cardListRow` (`CardChromeLintTests`).

/// One field of the form: `DynamicParameter.tsx`'s label, its control and
/// its diagnostics.
struct WorkspaceParameterFieldView: View {
    let row: ParameterForm.Row
    let form: ParameterForm
    @Binding var revealed: Set<String>
    @State private var showsParameterOptions = false

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                FlowRow(spacing: CoderMetrics.space8) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(verbatim: row.title)
                            .coderTextStyle(.rowTitle)
                            .foregroundStyle(CoderColor.contentPrimary)
                        if row.required {
                            Text(verbatim: "*")
                                .coderTextStyle(.rowTitle)
                                .foregroundStyle(CoderColor.destructive)
                        }
                    }
                    if row.immutable { CapsuleBadge(L10n.string("parameters.immutable"), color: CoderColor.warning) }
                    if row.ephemeral { CapsuleBadge(L10n.string("parameters.ephemeral"), color: CoderColor.contentLink) }
                    if row.preset { CapsuleBadge(L10n.string("parameters.preset"), color: CoderColor.contentSecondary) }
                    if row.missingRequired { CapsuleBadge(L10n.string("parameters.required"), color: CoderColor.destructive) }
                }
                if !row.description.isEmpty {
                    Text(verbatim: row.description)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(row.accessibilityTitle)
            control
                .disabled(row.disabled)
            ForEach(Array(row.diagnostics.enumerated()), id: \.offset) { _, diagnostic in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: diagnostic.summary).fontWeight(.medium)
                    if !diagnostic.detail.isEmpty { Text(verbatim: diagnostic.detail) }
                }
                .coderTextStyle(.caption)
                .foregroundStyle(diagnostic.severity == .error ? CoderColor.destructive : CoderColor.warning)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var text: Binding<String> {
        Binding(get: { row.rawValue }, set: { form.setValue($0, for: row.name) })
    }

    private var isOn: Binding<Bool> {
        Binding(get: { row.rawValue == "true" }, set: { form.setValue($0 ? "true" : "false", for: row.name) })
    }

    @ViewBuilder
    private var control: some View {
        switch row.control {
        case .text(false) where row.disabled, .textArea(false) where row.disabled, .number where row.disabled:
            // A field that takes no input wraps its value instead of
            // cutting it off at large text sizes.
            Text(verbatim: row.rawValue.isEmpty ? row.placeholder : row.rawValue)
                .foregroundStyle(row.rawValue.isEmpty ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(ParameterFieldChrome(disabled: true))
                .textSelection(.enabled)
                .accessibilityLabel(row.title)
                .accessibilityValue(row.accessibilityValue)
        case .text(let masked):
            maskable(masked: masked, axis: .horizontal)
        case .textArea(let masked):
            maskable(masked: masked, axis: .vertical)
        case .number:
            field(TextField(row.title, text: text, prompt: prompt).keyboardType(.numbersAndPunctuation))
        case .dropdown(let options):
            // The web's select trigger: a field showing the option's name.
            Menu {
                Picker(row.title, selection: Binding(
                    get: { row.rawValue },
                    set: { form.setValue($0, for: row.name) }
                )) {
                    ForEach(options, id: \.value.value) { option in
                        Text(verbatim: option.name).tag(option.value.value)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: CoderMetrics.space8) {
                    let selected = options.first { $0.value.value == row.rawValue }?.name
                    Text(verbatim: selected ?? (row.placeholder.isEmpty ? L10n.string("parameters.selectOption") : row.placeholder))
                        .foregroundStyle(selected == nil ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .accessibilityHidden(true)
                }
                // The disabled button already dims its label.
                .modifier(ParameterFieldChrome(disabled: false))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .disabled(row.disabled)
            .accessibilityLabel(row.title)
            .accessibilityValue(row.value)
        case .radio(let options):
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                ForEach(options, id: \.value.value) { option in
                    radioOption(option)
                }
            }
        case .toggle:
            Toggle(row.title, isOn: isOn)
                .toggleStyle(.coderSwitch)
                .labelsHidden()
        case .checkbox(let label):
            Toggle(isOn: isOn) {
                Text(verbatim: label.isEmpty ? row.title : label)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
            }
            .toggleStyle(ParameterCheckboxStyle())
        case .slider(let min, let max):
            let value = Double(row.rawValue).map { Swift.min(Swift.max($0, Double(min)), Double(max)) } ?? Double(min)
            HStack(spacing: CoderMetrics.space12) {
                Slider(
                    value: Binding(get: { value }, set: { form.setValue(String(Int($0.rounded())), for: row.name) }),
                    in: Double(min)...Double(Swift.max(max, min + 1)),
                    step: 1
                )
                .accessibilityLabel(row.title)
                .accessibilityValue(row.rawValue)
                Text(verbatim: row.rawValue.isEmpty ? String(min) : row.rawValue)
                    .coderTextStyle(.rowTitle)
                    .monospacedDigit()
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityHidden(true)
            }
        case .multiSelect(let options):
            multiSelect(options)
        case .tags:
            ParameterTagsField(row: row, form: form)
        case .error:
            EmptyView()
        case .readOnly:
            WorkspaceParameterValueText(row: row)
        }
    }

    /// `MultiSelectCombobox` (`DynamicParameter.tsx:347-395`): the chosen
    /// options as chips, each with its remove button, and the options in a
    /// menu with checks, or a list with a search from eleven options on. A
    /// value that is no option keeps a chip with the value itself.
    private func multiSelect(_ options: [PreviewParameterOption]) -> some View {
        let values = ParameterForm.listValues(row.rawValue)
        let label = HStack(spacing: CoderMetrics.space8) {
            if values.isEmpty {
                Text(verbatim: row.placeholder.isEmpty ? L10n.string("parameters.selectOption") : row.placeholder)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(minWidth: values.isEmpty ? nil : CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        return HStack(alignment: .center, spacing: CoderMetrics.space8) {
            if !values.isEmpty {
                ParameterChips(values: values, names: Dictionary(options.map { ($0.value.value, $0.name) }) { first, _ in first }, removable: !row.disabled) {
                    form.removeListValue($0, for: row.name)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if options.count <= 10 {
                Menu {
                    ForEach(options, id: \.value.value) { option in
                        Toggle(option.name, isOn: Binding(
                            get: { ParameterForm.listValues(form.value(row.name)).contains(option.value.value) },
                            set: { _ in form.toggleOption(option.value.value, for: row.name) }
                        ))
                    }
                } label: { label }
                .buttonStyle(.plain)
                .menuActionDismissBehavior(.disabled)
                .menuOrder(.fixed)
                .disabled(row.disabled)
                .accessibilityLabel(row.title)
                .accessibilityValue(row.value)
            } else {
                Button {
                    showsParameterOptions = true
                } label: { label }
                .buttonStyle(.plain)
                .sheet(isPresented: $showsParameterOptions) {
                    ParameterOptionsList(row: row, form: form, options: options)
                }
                .disabled(row.disabled)
                .accessibilityLabel(row.title)
                .accessibilityValue(row.value)
            }
        }
        .coderTextStyle(.body)
        .padding(.leading, CoderMetrics.space12)
        .padding(.trailing, values.isEmpty ? CoderMetrics.space12 : 0)
        .padding(.vertical, values.isEmpty ? 0 : CoderMetrics.space4)
        .frame(minHeight: CoderMetrics.touchTarget)
        .background(RoundedRectangle(cornerRadius: 8).fill(CoderColor.surfacePrimary))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(CoderColor.borderSecondary))
        .opacity(row.disabled ? 0.5 : 1)
    }

    private var prompt: Text? {
        row.placeholder.isEmpty ? nil : Text(verbatim: row.placeholder)
    }

    /// A masked field types into a secure field and shows its value only
    /// while its eye button is on (`MaskableInput`, `DynamicParameter.tsx:478-578`).
    @ViewBuilder
    private func maskable(masked: Bool, axis: Axis) -> some View {
        if masked {
            HStack(spacing: CoderMetrics.space8) {
                if revealed.contains(row.name) {
                    field(TextField(row.title, text: text, prompt: prompt, axis: axis).lineLimit(axis == .vertical ? 3...10 : 1...1))
                } else {
                    field(SecureField(row.title, text: text, prompt: prompt))
                }
                Button {
                    if revealed.contains(row.name) { revealed.remove(row.name) } else { revealed.insert(row.name) }
                } label: {
                    Image(systemName: revealed.contains(row.name) ? "eye.slash" : "eye")
                        .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityLabel(L10n.string(revealed.contains(row.name) ? "parameters.hideValue" : "parameters.showValue"))
            }
        } else {
            field(TextField(row.title, text: text, prompt: prompt, axis: axis).lineLimit(axis == .vertical ? 3...10 : 1...1))
        }
    }

    private func field(_ content: some View) -> some View {
        content
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .foregroundStyle(CoderColor.contentPrimary)
            .modifier(ParameterFieldChrome(disabled: row.disabled))
    }

    private func radioOption(_ option: PreviewParameterOption) -> some View {
        let selected = row.rawValue == option.value.value
        return Button {
            form.setValue(option.value.value, for: row.name)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? CoderColor.contentPrimary : CoderColor.borderControl)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: option.name)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if !option.description.isEmpty {
                        Text(verbatim: option.description)
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(row.disabled ? 0.5 : 1)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The web's input box around a field or a select's value.
struct ParameterFieldChrome: ViewModifier {
    let disabled: Bool

    func body(content: Content) -> some View {
        content
            .coderTextStyle(.body)
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.vertical, CoderMetrics.space8)
            .frame(minHeight: CoderMetrics.touchTarget)
            .background(RoundedRectangle(cornerRadius: 8).fill(CoderColor.surfacePrimary))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(CoderColor.borderSecondary))
            .opacity(disabled ? 0.5 : 1)
    }
}

/// The web's checkbox: a box that fills with a check, then its label.
private struct ParameterCheckboxStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: CoderMetrics.space8) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isOn ? CoderColor.contentPrimary : CoderColor.borderControl)
                    .accessibilityHidden(true)
                configuration.label
            }
            .frame(minHeight: CoderMetrics.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The chosen values of a list field, wrapping onto new lines; a long
/// value wraps inside its chip.
private struct ParameterChips: View {
    let values: [String]
    let names: [String: String]
    let removable: Bool
    let onRemove: (String) -> Void

    var body: some View {
        FlowRow(spacing: CoderMetrics.space4) {
            ForEach(values, id: \.self) { value in
                let name = names[value] ?? value
                HStack(spacing: CoderMetrics.space4) {
                    Text(verbatim: name)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if removable {
                        Button {
                            onRemove(value)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(CoderColor.contentSecondary)
                                .frame(minWidth: 28, minHeight: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // `aria-label={`Remove ${value}`}`.
                        .accessibilityLabel(L10n.format("parameters.removeValue", name))
                    }
                }
                .padding(.leading, CoderMetrics.space8)
                .padding(.trailing, removable ? 0 : CoderMetrics.space8)
                .padding(.vertical, removable ? 0 : CoderMetrics.space4)
                .background(RoundedRectangle(cornerRadius: 6).fill(CoderColor.surfaceSecondary))
                .accessibilityElement(children: .contain)
            }
        }
    }
}

/// `TagInput` (`TagInput.tsx`): the tags as chips, then a field where ","
/// or Return adds the typed tag and leaving the field adds what is left.
/// With a hardware keyboard, Delete in the empty field takes the last tag
/// back to edit it; the software keyboard sends SwiftUI no such key.
private struct ParameterTagsField: View {
    let row: ParameterForm.Row
    let form: ParameterForm
    @FocusState private var focused: Bool

    private var draft: Binding<String> {
        Binding(get: { form.tagDrafts[row.name] ?? "" }, set: { form.setTagDraft($0, for: row.name) })
    }

    var body: some View {
        let values = ParameterForm.listValues(row.rawValue)
        VStack(alignment: .leading, spacing: CoderMetrics.space4) {
            VStack(alignment: .leading, spacing: CoderMetrics.space4) {
                if !values.isEmpty {
                    ParameterChips(values: values, names: [:], removable: !row.disabled) {
                        form.removeListValue($0, for: row.name)
                    }
                }
                if !row.disabled {
                    TextField(row.title, text: draft)
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focused)
                        .frame(minHeight: CoderMetrics.touchTarget - CoderMetrics.space8)
                        .onSubmit { form.commitTagDraft(for: row.name) }
                        .onChange(of: focused) { _, isFocused in
                            if !isFocused { form.commitTagDraft(for: row.name) }
                        }
                        .onKeyPress(.delete) {
                            guard draft.wrappedValue.isEmpty, let last = values.last else { return .ignored }
                            form.removeListValue(last, for: row.name)
                            form.setTagDraft(last, for: row.name)
                            return .handled
                        }
                }
            }
            .frame(maxWidth: .infinity, minHeight: CoderMetrics.touchTarget, alignment: .leading)
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.vertical, CoderMetrics.space4)
            .background(RoundedRectangle(cornerRadius: 8).fill(CoderColor.surfacePrimary))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(CoderColor.borderSecondary))
            .opacity(row.disabled ? 0.5 : 1)
            if !row.disabled {
                Text(L10n.string("parameters.tags.hint"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
