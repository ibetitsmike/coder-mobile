import DesignKit
import SwiftUI

/// A field that opens a menu. The menu lies over the field with a clear label: iOS morphs a menu's label
/// into the closing menu, so a field as the label would float over the form while it scrolls.
struct ParameterMenuField<MenuContent: View>: View {
    let title: String
    let text: String
    var isPlaceholder = false
    let accessibilityValue: String
    let disabled: Bool
    @ViewBuilder let content: () -> MenuContent

    var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            Text(verbatim: text)
                .foregroundStyle(isPlaceholder ? CoderColor.contentSecondary : CoderColor.contentPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
        }
        .modifier(ParameterFieldChrome(disabled: disabled))
        .accessibilityHidden(true)
        .overlay {
            Menu {
                content()
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
            .disabled(disabled)
            .accessibilityLabel(title)
            .accessibilityValue(accessibilityValue)
        }
    }
}
