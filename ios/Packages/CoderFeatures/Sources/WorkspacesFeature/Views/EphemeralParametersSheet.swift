import DesignKit
import SwiftUI

/// `EphemeralParametersDialog` (`EphemeralParametersDialog.tsx:44-88`), sized
/// to its content. Dismissing the sheet closes it without a build, like the
/// dialog's close.
struct EphemeralParametersSheet: View {
    let prompt: EphemeralParametersPrompt
    let actions: WorkspaceActionsModel
    @State private var contentHeight: CGFloat = 400

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: CoderMetrics.space16) {
                Text(L10n.string("ephemeral.title"))
                    .font(.headline)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .frame(maxWidth: .infinity)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(CoderColor.contentSecondary)
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    ForEach(prompt.parameters, id: \.name) { parameter in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: parameter.displayName.isEmpty ? parameter.name : parameter.displayName)
                                .fontWeight(.bold)
                                .foregroundStyle(CoderColor.contentPrimary)
                            if !parameter.description.isEmpty {
                                Text(verbatim: parameter.description)
                                    .font(.subheadline)
                                    .foregroundStyle(CoderColor.contentSecondary)
                            }
                        }
                    }
                }
                .padding(.leading, 24)
                Text(L10n.string("ephemeral.question"))
                    .foregroundStyle(CoderColor.contentSecondary)
                VStack(spacing: CoderMetrics.space8) {
                    Button {
                        actions.goToParameters(from: prompt)
                    } label: {
                        ActionLabel(title: L10n.string("ephemeral.goToParameters"))
                    }
                    .primaryActionStyle()
                    Button {
                        actions.continueAfterEphemeralPrompt(prompt)
                    } label: {
                        ActionLabel(title: L10n.string("ephemeral.continue"))
                    }
                    .outlineActionStyle()
                }
                .padding(.top, CoderMetrics.space8)
            }
            .padding(.horizontal, CoderMetrics.space16)
            .padding(.top, CoderMetrics.space24)
            .padding(.bottom, CoderMetrics.space16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
    }

    /// The count is bold in the primary color, as in the dialog's `<strong>`.
    private var message: AttributedString {
        let markdown = L10n.format("ephemeral.message", prompt.parameters.count)
        guard var text = try? AttributedString(markdown: markdown) else { return AttributedString(markdown) }
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].foregroundColor = CoderColor.contentPrimary
        }
        return text
    }
}
