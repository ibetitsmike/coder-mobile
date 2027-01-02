import DesignKit
import SwiftUI

/// Strings for the onboarding flow. Device-only copy from the design files
/// (`handoff/design/html/Onboarding-*.html`, docs/10 screens 01 to 06).
enum L10n {
    static func string(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: nil)
    }

    static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: string(key), locale: .current, arguments: arguments)
    }
}

/// The common layout of an onboarding step: a scrolling body on the ink
/// background, and the actions pinned to the bottom. At accessibility sizes the pinned actions
/// would take about half the screen and cut the body to a sliver, so they
/// scroll after it instead.
struct OnboardingScaffold<Content: View, Actions: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @Environment(\.onboardingBranded) private var branded
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let scrollsActions = dynamicTypeSize.isAccessibilitySize
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content
                if scrollsActions {
                    VStack(spacing: CoderMetrics.space12) { actions }
                        .padding(.top, CoderMetrics.space24)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, CoderMetrics.onboardingMargin)
            .padding(.top, CoderMetrics.space24)
            .padding(.bottom, CoderMetrics.space24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            if !scrollsActions {
                VStack(spacing: CoderMetrics.space12) {
                    actions
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, CoderMetrics.onboardingMargin)
                .padding(.bottom, CoderMetrics.space8)
                .padding(.top, CoderMetrics.space8)
                .background(CoderColor.surfacePrimary)
            }
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .onboardingChrome(branded: branded)
    }
}

/// An onboarding step whose body contains grouped rows. The body is an
/// inset grouped `List` (docs/09, `k-group`); free content goes in rows with
/// `plainListRow()`; the actions follow `OnboardingScaffold`'s rule.
/// Inset grouped sections clip their first and last rows
/// to the rounded corners even when the row background is clear, so wrapped
/// free text that ends a section belongs in the section footer.
struct OnboardingListScaffold<Content: View, Actions: View>: View {
    /// The cards are outlines that the rows draw with `outlinedCardRow`. Then everything
    /// is a row: a plain list keeps section headers and footers in sight while it scrolls.
    var outlinesCards = false
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    @State private var contentHeight: CGFloat = 0
    @State private var actionsHeight: CGFloat = 0
    @Environment(\.onboardingBranded) private var branded
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let scrollsActions = dynamicTypeSize.isAccessibilitySize
        List {
            content
            if scrollsActions, outlinesCards {
                // Each action is a row of its own: a row with two buttons runs both.
                Group { actions }
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .plainListRow(top: CoderMetrics.space12)
            } else if scrollsActions {
                // A footer, not a row: a row with two buttons runs both.
                Section {} footer: {
                    VStack(spacing: CoderMetrics.space12) { actions }
                        .frame(maxWidth: 560)
                        .frame(maxWidth: .infinity)
                        .onboardingSectionText()
                }
            }
        }
        .modifier(OnboardingListStyle(outlinesCards: outlinesCards))
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { contentHeight = $1 }
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListRowHeight, 0)
        .safeAreaInset(edge: .bottom) {
            if !scrollsActions {
                VStack(spacing: CoderMetrics.space12) {
                    actions
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, CoderMetrics.onboardingMargin)
                .padding(.vertical, CoderMetrics.space8)
                .frame(maxWidth: .infinity)
                .background(CoderColor.surfacePrimary)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionsHeight = $0 }
            }
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .preference(key: OnboardingListHeight.self, value: contentHeight + actionsHeight)
        .onboardingChrome(branded: branded)
    }
}

/// The inset grouped list's own margin is 16 pt; onboarding text sits at 24 pt (docs/09).
let onboardingTextInset = CoderMetrics.onboardingMargin - CoderMetrics.listMargin

private struct OnboardingListStyle: ViewModifier {
    let outlinesCards: Bool

    func body(content: Content) -> some View {
        if outlinesCards {
            // A grouped list would clip the outlines. The margin is the grouped list's.
            content.listStyle(.plain)
                .contentMargins(.horizontal, CoderMetrics.listMargin, for: .scrollContent)
                .listSectionMargins(.vertical, 0)
        } else {
            content.listStyle(.insetGrouped)
                .listSectionSpacing(CoderMetrics.space24)
        }
    }
}

/// The height that shows all of an `OnboardingListScaffold`, without the safe area.
struct OnboardingListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    fileprivate static var plainRowInset: CGFloat { onboardingTextInset }

    /// A list row that shows free content on the screen background.
    func plainListRow(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: Self.plainRowInset, bottom: bottom, trailing: Self.plainRowInset))
    }

    /// A row of an outlined card, as wide as the text around it. `top` is the space over the card.
    func outlinedCardRow(_ position: CardPosition, top: CGFloat = 0) -> some View {
        let verticalInset: CGFloat = 10
        let horizontalInset = onboardingTextInset + CoderMetrics.space16
        return self
            .frame(minHeight: CoderMetrics.rowMinHeight - 2 * verticalInset)
            .listRowInsets(EdgeInsets(
                top: top + verticalInset, leading: horizontalInset,
                bottom: verticalInset, trailing: horizontalInset
            ))
            .listRowBackground(
                CardRowBackground(position, cornerRadius: 10)
                    .padding(.top, top)
                    .padding(.horizontal, onboardingTextInset)
            )
            .listRowSeparator(.hidden)
    }

    /// Section header or footer text, moved from the system's 20 pt text
    /// inset (measured on iOS 26) to the onboarding margin.
    func onboardingSectionText() -> some View {
        self.padding(.horizontal, onboardingTextInset - 20)
            .textCase(nil)
    }
}
