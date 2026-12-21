import CoderModels
import DesignKit
import SwiftUI

/// Screen 01 Welcome (docs/10). Says what the app is and that it needs an
/// existing deployment.
public struct WelcomeView: View {
    var onConnect: () -> Void
    /// Nil where the built-in demo is not offered.
    var onTryDemo: (() -> Void)?
    @Environment(\.openURL) private var openURL

    public init(onConnect: @escaping () -> Void, onTryDemo: (() -> Void)? = nil) {
        self.onConnect = onConnect
        self.onTryDemo = onTryDemo
    }

    public var body: some View {
        OnboardingScaffold(step: nil) {
            HStack(alignment: .center) {
                CoderWordmark().frame(height: 22)
                Spacer()
                Text(L10n.string("welcome.badge"))
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
            }

            Text(L10n.string("welcome.headline"))
                .coderTextStyle(.display)
                .foregroundStyle(CoderColor.contentPrimary)
                .padding(.top, CoderMetrics.space40 + CoderMetrics.space8)
                .accessibilityAddTraits(.isHeader)

            Text(L10n.string("welcome.body"))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.top, CoderMetrics.space20)

            WelcomeIllustration()
                .padding(.top, CoderMetrics.space32)
        } actions: {
            Label {
                Text(L10n.string("welcome.footnote"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            } icon: {
                Image(systemName: "lock")
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, CoderMetrics.space8)

            Button(action: onConnect) {
                ActionLabel(title: L10n.string("welcome.connect"))
            }
            .primaryActionStyle()

            Button {
                openURL(URL(string: "https://coder.com/docs")!)
            } label: {
                ActionLabel(title: L10n.string("welcome.what_is_coder"))
            }
            .outlineActionStyle(border: CoderColor.borderSecondary)

            if let onTryDemo {
                TryDemoButton(action: onTryDemo)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Opens the built-in demo: the app over sample data, with no deployment.
struct TryDemoButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ActionLabel(title: L10n.string("welcome.try_demo"))
        }
        .outlineActionStyle(border: CoderColor.borderSecondary)
    }
}

/// The static sample of the three states a user cares about. Decorative:
/// VoiceOver reads one summary label.
private struct WelcomeIllustration: View {
    var body: some View {
        VStack(spacing: 0) {
            row(status: .running, title: L10n.string("welcome.sample.1.title"), subtitle: ChatStatusAppearance(.running).label, pr: nil, trailing: .diff(42, 7))
            Divider().overlay(CoderColor.border)
            row(status: .error, title: L10n.string("welcome.sample.2.title"), subtitle: ChatStatusAppearance(.error).label, pr: nil, trailing: .text("2m"))
            Divider().overlay(CoderColor.border)
            row(status: .waiting, title: L10n.string("welcome.sample.3.title"), subtitle: PullRequestIndicator.open.accessibilityLabel, pr: .open, trailing: .diff(318, 24))
        }
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(CoderColor.border))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.string("welcome.sample.summary"))
    }

    private enum Trailing {
        case diff(Int, Int)
        case text(String)
    }

    private func row(status: ChatStatus, title: String, subtitle: String, pr: PullRequestIndicator?, trailing: Trailing) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            ChatStatusGlyph(status)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if let pr { PullRequestGlyph(pr) }
                    Text(subtitle)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: CoderMetrics.space8)
            switch trailing {
            case .diff(let additions, let deletions):
                DiffStatText(additions: additions, deletions: deletions)
            case .text(let text):
                Text(verbatim: text)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, 10)
        .frame(minHeight: CoderMetrics.rowMinHeight)
    }
}
