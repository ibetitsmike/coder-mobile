import SwiftUI

/// The Coder wordmark from `design/assets/logos/Logo-white.svg`.
public struct CoderWordmark: View {
    public init() {}

    public var body: some View {
        Image("CoderWordmark", bundle: .module)
            .resizable()
            .renderingMode(.template)
            .aspectRatio(447.0 / 68.0, contentMode: .fit)
            .foregroundStyle(CoderColor.contentPrimary)
            .accessibilityLabel(Text(verbatim: "Coder"))
    }
}
