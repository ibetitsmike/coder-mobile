import SwiftUI

extension EnvironmentValues {
    /// A word that marks the signed-in account wherever its avatar shows,
    /// such as "Demo" in the built-in demo. Nil for an ordinary account.
    @Entry public var accountBadge: String?
    /// Leaves the built-in demo. Nil for an ordinary account.
    @Entry public var exitDemo: ExitDemoAction?
}

/// One action serves the whole session, so any two are equal and the views
/// that read it do not update for it.
public struct ExitDemoAction: Equatable {
    private let perform: @MainActor () -> Void

    public init(_ perform: @escaping @MainActor () -> Void) { self.perform = perform }

    @MainActor public func callAsFunction() { perform() }

    public static func == (_: ExitDemoAction, _: ExitDemoAction) -> Bool { true }
}

/// "Demo" left of a page's title; a tap leaves the demo at once. Draws
/// nothing outside the demo.
public struct ExitDemoBadge: View {
    @Environment(\.accountBadge) private var text
    @Environment(\.exitDemo) private var exit

    let showsIcon: Bool

    public init(showsIcon: Bool = true) { self.showsIcon = showsIcon }

    public var body: some View {
        if let text, let exit {
            Button { exit() } label: {
                HStack(spacing: CoderMetrics.space4) {
                    Text(verbatim: text).coderTextStyle(.meta, size: 13)
                    if showsIcon {
                        Image(systemName: "rectangle.portrait.and.arrow.right").font(.system(size: 11, weight: .medium))
                    }
                }
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.horizontal, 7)
                .frame(minHeight: 24)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(CoderColor.surfaceTertiary))
                .frame(minWidth: CoderMetrics.touchTarget, minHeight: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            // The bar keeps its height, as the title beside it does.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel(DK.string("account.exitDemo"))
            .accessibilityShowsLargeContentViewer {
                Label(DK.string("account.exitDemo"), systemImage: "rectangle.portrait.and.arrow.right")
            }
        }
    }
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
