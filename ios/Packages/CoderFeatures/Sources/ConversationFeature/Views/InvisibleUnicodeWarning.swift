import DesignKit
import SwiftUI

/// The composer's invisible Unicode `Alert` (`AP/components/AgentChatInput.tsx:1136-1146`,
/// `components/Alert/Alert.tsx:13-29`, `:60-64`): the message is sent as
/// typed, so the warning only informs.
struct InvisibleUnicodeWarning: View {
    let text: String

    var body: some View {
        CardIconStack {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(CoderColor.borderWarning)
                .accessibilityHidden(true)
        } content: {
            Text(verbatim: text)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: CoderMetrics.cardRadius, style: .continuous).strokeBorder(CoderColor.border))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// A warning about hidden characters in the text, or else the note that the
/// shared text lost its own (DECISIONS P100).
func hiddenCharactersNotice(count: Int, removed: Bool) -> String? {
    switch count {
    case 0: removed ? L10n.string("composer.invisible.removed") : nil
    case 1: L10n.string("composer.invisible.one")
    default: L10n.format("composer.invisible.many", count)
    }
}
