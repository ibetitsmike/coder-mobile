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

/// The short logo, the C and the block of the wordmark. It is decoration.
struct CoderLogoMark: View {
    static let size = CGSize(width: 34.5, height: 16)

    var body: some View {
        Image("CoderLogoMark", bundle: .module)
            .resizable()
            .renderingMode(.template)
            .frame(width: Self.size.width, height: Self.size.height)
            .foregroundStyle(CoderColor.contentPrimary)
            .accessibilityHidden(true)
    }
}
