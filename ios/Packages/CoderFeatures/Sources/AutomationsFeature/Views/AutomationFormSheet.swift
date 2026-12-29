import SwiftUI

public extension View {
    func automationFormSheet(forms: AutomationForms, isOffline: Bool) -> some View {
        modifier(AutomationFormPresentation(forms: forms, isOffline: isOffline))
    }
}

private struct AutomationFormPresentation: ViewModifier {
    @Bindable var forms: AutomationForms
    let isOffline: Bool

    func body(content: Content) -> some View {
        content.sheet(
            item: Binding(
                get: { forms.editor },
                set: { editor in
                    if editor == nil { forms.close() }
                }
            )
        ) { editor in
            AutomationFormView(
                editor: editor,
                choices: forms.choices!,
                automation: forms.automation,
                isOffline: isOffline,
                onClose: forms.close
            )
        }
    }
}
