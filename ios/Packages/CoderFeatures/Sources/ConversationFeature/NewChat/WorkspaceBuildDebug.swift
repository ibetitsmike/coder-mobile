import CoderModels
import Foundation

/// The "Debug with Coder Agents" prefill for a failed build
/// (`AP/utils/workspaceBuildDebug.ts`). The text must match the web's byte
/// for byte, since chatd sees the same attachment from either client.
public enum WorkspaceBuildDebug {
    /// `debugWorkspaceBuildLogsMaxBytes`: the same value as
    /// chatprompt.syntheticPasteInlineBudget. chatd sends a file attachment
    /// uncut on every turn, so this bounds the prompt.
    public static let logsMaxBytes = 128 * 1024
    /// `job.error` has no server-side limit; Terraform puts the summary first.
    static let jobErrorMaxBytes = 8 * 1024
    static let omittedMarker = "[earlier output omitted to fit the attachment size limit]\n"

    /// `debugWorkspaceBuildPrompt` (`workspaceBuildDebug.ts:3-4`).
    public static func prompt(_ build: WorkspaceBuild) -> String {
        let transition = build.transition.rawValue
        return "Workspace \(build.workspaceOwnerName)/\(build.workspaceName) failed to \(transition). Review the attached log information, determine why the workspace failed to \(transition), and what resolving action the user can take. Respond with a 2-3 sentence summary of what the problem is and the action the user can take. Be concise, and keep it at a 15-year-old level. Do not start a new workspace."
    }

    /// `debugWorkspaceBuildLogsFileName` (`workspaceBuildDebug.ts:8-12`).
    public static func logsFileName(_ build: WorkspaceBuild) -> String {
        "workspace-build-logs-\(build.workspaceOwnerName)-\(build.workspaceName)-\(build.buildNumber).txt"
    }

    /// `formatWorkspaceBuildLogsForDebug` (`workspaceBuildDebug.ts:50-109`):
    /// a header, then as much of the newest log output as fits the budget.
    public static func formatLogs(_ build: WorkspaceBuild, _ logs: [ProvisionerJobLog]) -> String {
        var header = [
            "Workspace: \(build.workspaceOwnerName)/\(build.workspaceName)",
            "Template version: \(build.templateVersionName)",
            "Build: #\(build.buildNumber) (\(build.transition.rawValue), reason: \(build.reason.rawValue))",
            "Build status: \(build.status.rawValue)",
        ]
        if let code = build.job.errorCode?.rawValue, !code.isEmpty {
            header.append("Job error code: \(code)")
        }
        if let jobError = build.job.error, !jobError.isEmpty {
            let error = utf8Head(jobError, maxBytes: jobErrorMaxBytes)
            let truncated = error.utf8.count != jobError.utf8.count
            header.append("Job error: \(error)\(truncated ? " (error truncated)" : "")")
        }
        if build.job.logsOverflowed {
            header.append("Note: the build hit the provisioner log limit, so the end of the log is missing.")
        }
        header.append(contentsOf: ["", "Build logs:"])

        var lines: [String] = []
        var stage: String?
        for log in logs {
            if log.stage != stage {
                stage = log.stage
                lines.append(contentsOf: ["", "=== \(log.stage) (\(log.createdAt.rawValue)) ==="])
            }
            lines.append("[\(log.logLevel.rawValue)] \(log.output)")
        }
        if logs.isEmpty {
            lines.append("(no build logs were recorded)")
        }

        let headerText = header.joined(separator: "\n") + "\n"
        let body = lines.joined(separator: "\n") + "\n"
        let bodyBudget = logsMaxBytes - headerText.utf8.count
        if body.utf8.count <= bodyBudget {
            return headerText + body
        }
        return headerText + omittedMarker + utf8Tail(body, maxBytes: bodyBudget - omittedMarker.utf8.count)
    }

    /// `truncateUtf8(text, maxBytes, { keep: "head" })`: whole characters
    /// only, as `TextEncoder.encodeInto` writes them.
    static func utf8Head(_ text: String, maxBytes: Int) -> String {
        let bytes = Array(text.utf8)
        guard bytes.count > maxBytes else { return text }
        guard maxBytes > 0 else { return "" }
        var end = maxBytes
        while end > 0, bytes[end] & 0xC0 == 0x80 { end -= 1 }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    /// `truncateUtf8(text, maxBytes, { keep: "tail" })`: the tail starts on
    /// a character boundary, so it may be shorter than `maxBytes`.
    static func utf8Tail(_ text: String, maxBytes: Int) -> String {
        let bytes = Array(text.utf8)
        guard bytes.count > maxBytes else { return text }
        var start = bytes.count - max(maxBytes, 0)
        while start < bytes.count, bytes[start] & 0xC0 == 0x80 { start += 1 }
        return String(decoding: bytes[start...], as: UTF8.self)
    }
}
