#if DEBUG
import CoderAPI
import DiffKit
import Foundation
import PanelFeature
import SwiftUI

/// The Working diff of three files (DECISIONS P71): run.go opens its hidden lines, stale.go no longer matches its diff, and old.go's workspace agent is out of date.
@MainActor
enum HiddenLinesHarness {
    nonisolated static let screenIDs = ["Debug-HiddenLines-File", "Debug-HiddenLines-Inline", "Debug-HiddenLines-Split"]

    static func screen(_ id: String) -> AnyView? {
        let panel = PanelHarness.panel(diff: diff, localFiles: files, pullRequests: [])
        if id.hasSuffix("-Split") { panel.git.setDiffStyle(.split) }
        return AnyView(HiddenLinesScreen(panel: panel, isInline: !id.hasSuffix("-File")))
    }

    private static let diff = ["agent/run.go", "agent/stale.go", "agent/old.go"]
        .map { file($0) }.joined()

    nonisolated static let files = LocalFileReader(
        isAvailable: { _ in true },
        read: { _, path in
            try await Task.sleep(for: .milliseconds(600))
            return try readFile(path)
        }
    )

    nonisolated private static func readFile(_ path: String) throws -> WorkspaceText {
        switch path {
        case "agent/run.go":
            return WorkspaceText(
                lines(1...149) + "\tclock.Advance(interval)\n\tclock.Wait()\n"
                    + lines(151...176) + "\treturn nil\n" + lines(178...420)
            )
        case "agent/stale.go":
            return WorkspaceText("changed\n")
        default:
            throw APIError.http(
                status: 409,
                response: APIErrorResponse(
                    message: "Your workspace agent is out of date.",
                    detail: "Restart your workspace to expand the diff."
                ),
                body: nil
            )
        }
    }

    nonisolated private static func lines(_ range: ClosedRange<Int>) -> String {
        range.map { line($0) + "\n" }.joined()
    }

    nonisolated private static func line(_ n: Int) -> String {
        "\tlog.Print(\(n))"
    }

    nonisolated private static func file(_ path: String) -> String {
        """
        diff --git a/\(path) b/\(path)
        index 3b18e51..a9c2f04 100644
        --- a/\(path)
        +++ b/\(path)
        @@ -149,3 +149,4 @@ func run() {
         \(line(149))
        -\(line(150))
        +\tclock.Advance(interval)
        +\tclock.Wait()
         \(line(151))
        @@ -176,3 +177,3 @@ func run() {
         \(line(176))
        -\(line(177))
        +\treturn nil
         \(line(178))

        """
    }
}

private struct HiddenLinesScreen: View {
    let panel: ChatPanelModel
    let isInline: Bool

    var body: some View {
        GitChangeBadgesScreen(panel: panel, isInline: isInline)
            .task { await panel.runWorkspaceWatch() }
            .task(id: panel.isAgentConnected) { await panel.runGitWatcher() }
    }
}
#endif
