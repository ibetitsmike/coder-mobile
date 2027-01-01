import SwiftUI

extension EnvironmentValues {
    /// A word that marks the signed-in account wherever its avatar shows,
    /// such as "Demo" in the built-in demo. Nil for an ordinary account.
    @Entry public var accountBadge: String?
}

/// The account's badge beside its avatar. Draws nothing without one.
public struct AccountBadge: View {
    @Environment(\.accountBadge) private var text

    public init() {}

    public var body: some View {
        if let text {
            Text(verbatim: text)
                .coderTextStyle(.meta, size: 11)
                .foregroundStyle(CoderColor.warning)
                .padding(.horizontal, 8)
                .frame(minHeight: 22)
                .background(Capsule().fill(CoderColor.warning.opacity(0.14)))
                .overlay(Capsule().strokeBorder(CoderColor.borderWarning.opacity(0.4)))
                .fixedSize()
        }
    }
}
