#if DEBUG
import AgentsFeature
import CoderModels
import SwiftUI

/// Check My Agents' snippet on a platter as wide as the one Shortcuts and
/// Siri draw over another app, light and dark. `defaults write com.coder.ios
/// CoderDigestFixture -bool YES` makes the intent itself return `digest()`,
/// so the real platter can be checked without a deployment.
@MainActor
enum AgentsDigestHarness {
    nonisolated static let screenIDs = [
        "Debug-DigestSnippet", "Debug-DigestSnippet-Many", "Debug-DigestSnippet-Locked",
        "Debug-DigestSnippet-Unproposed", "Debug-DigestSnippet-Folded",
    ]
    static let fixtureKey = "CoderDigestFixture"

    static var usesFixture: Bool { UserDefaults.standard.bool(forKey: fixtureKey) }

    static func digest(many: Bool = false) -> AgentsDigest {
        let now = Date()
        func chat(_ n: Int, _ title: String) -> Chat {
            AgentsHarness.chat(n, title, status: "waiting", ago: 3_600, now: now, extra: [:])
        }
        let needsYou = [chat(901, "Review optional workspace creation for subagents")]
            + (many ? [chat(902, "Design and implement root chat workspace isolation"),
                       chat(903, "Migrate auth callbacks to OIDC"), chat(904, "Paginate audit log queries")] : [])
        let failed = many ? [chat(905, "Fix flaky provisioner test on the Windows runners")] : []
        let finished = [
            chat(906, "Fork maintainer"),
            chat(907, "Set up voice assistant testing"),
            chat(908, "Document workspace sharing"),
            chat(909, "Bump Go to 1.26"),
            chat(910, "Release notes for v2.31"),
            chat(911, "Add durable background checks for workspace updates"),
            chat(912, "Review the build logs"),
        ]
        return AgentsDigest(needsYou: needsYou, failed: failed, finished: finished, working: many ? 3 : 0)
    }

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-DigestSnippet": AnyView(HarnessDigestPlatters(digest: digest()))
        case "Debug-DigestSnippet-Many": AnyView(HarnessDigestPlatters(digest: digest(many: true)))
        case "Debug-DigestSnippet-Locked": AnyView(HarnessDigestPlatters(digest: nil))
        case "Debug-DigestSnippet-Unproposed": AnyView(HarnessDigestPlatters(digest: digest(), unproposed: true))
        case "Debug-DigestSnippet-Folded": AnyView(HarnessDigestPlatters(digest: digest(), proposedWidth: 466))
        default: nil
        }
    }
}

/// The snippet twice, on a dark and a light platter 350 pt wide, under the
/// dialog line the intent returns with it.
private struct HarnessDigestPlatters: View {
    let digest: AgentsDigest?
    var unproposed = false
    var proposedWidth: CGFloat = 350
    /// What the intent returns: names hidden for the locked variant.
    private var output: AgentsDigest.Output {
        (digest ?? AgentsDigestHarness.digest()).output(deviceLocked: digest == nil)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                platter(.dark)
                platter(.light)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.35))
    }

    private func platter(_ scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: output.supporting)
                .font(.body)
                .padding(.horizontal, 16)
                .padding(.top, 14)
            AgentsDigestSnippet(digest: digest)
                .fixedSize(horizontal: unproposed, vertical: false)
                .frame(width: proposedWidth)
                .frame(width: 350)
        }
        .frame(width: 350)
        .clipped()
        .background(.regularMaterial, in: .rect(cornerRadius: 32))
        .environment(\.colorScheme, scheme)
    }
}
#endif
