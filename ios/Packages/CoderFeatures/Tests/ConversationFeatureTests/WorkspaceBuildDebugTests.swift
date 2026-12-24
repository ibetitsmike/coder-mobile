import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

/// `mockFailedBuild` and `mockLogs` of `workspaceBuildDebug.test.ts:10-53`.
private func failedBuild(_ overrides: (inout WorkspaceBuild) -> Void = { _ in }) throws -> WorkspaceBuild {
    var build = try WireJSON.decoder.decode(Workspace.self, from: Fixture.data("workspace-detail", "captured-local")).latestBuild
    build.workspaceOwnerName = "dfraley"
    build.workspaceName = "my-workspace"
    build.templateVersionName = "v1.2.3"
    build.buildNumber = 7
    build.transition = .start
    build.reason = .initiator
    build.status = .failed
    build.job.status = .failed
    build.job.error = "terraform plan: exit status 1"
    build.job.errorCode = .requiredTemplateVariables
    build.job.logsOverflowed = false
    overrides(&build)
    return build
}

private func log(_ id: Int64, _ createdAt: String, _ level: String, _ stage: String, _ output: String, source: String = "provisioner") throws -> ProvisionerJobLog {
    try WireJSON.decoder.decode(ProvisionerJobLog.self, from: JSONSerialization.data(withJSONObject: [
        "id": id, "created_at": createdAt, "log_source": source, "log_level": level, "stage": stage, "output": output,
    ]))
}

private func mockLogs() throws -> [ProvisionerJobLog] {
    [
        try log(1, "2024-01-01T00:00:00.000Z", "info", "Setting up", "", source: "provisioner_daemon"),
        try log(2, "2024-01-01T00:00:01.000Z", "debug", "Planning infrastructure", "Initializing the backend..."),
        try log(3, "2024-01-01T00:00:02.000Z", "error", "Planning infrastructure", "Error: Invalid value for variable"),
    ]
}

private func logLines(_ count: Int, _ output: (Int) -> String) throws -> [ProvisionerJobLog] {
    try (0..<count).map { try log(Int64($0), "2024-01-01T00:00:00.000Z", "info", "Starting workspace", output($0)) }
}

@Suite("Debug prefill text (workspaceBuildDebug.test.ts)")
struct WorkspaceBuildDebugTextTests {
    @Test("The prompt names the workspace and the failed transition")
    func prompt() throws {
        let prompt = WorkspaceBuildDebug.prompt(try failedBuild { $0.transition = .stop })
        #expect(prompt.hasPrefix("Workspace dfraley/my-workspace failed to stop."))
        #expect(prompt.components(separatedBy: "failed to stop").count - 1 == 2)
        #expect(!prompt.contains("failed to start"))
    }

    @Test("The file is named after the owner, workspace and build number")
    func fileName() throws {
        #expect(WorkspaceBuildDebug.logsFileName(try failedBuild()) == "workspace-build-logs-dfraley-my-workspace-7.txt")
    }

    @Test("The text has the build summary, the job error and the logs grouped by stage")
    func summary() throws {
        let text = WorkspaceBuildDebug.formatLogs(try failedBuild(), try mockLogs())
        #expect(text == [
            "Workspace: dfraley/my-workspace",
            "Template version: v1.2.3",
            "Build: #7 (start, reason: initiator)",
            "Build status: failed",
            "Job error code: REQUIRED_TEMPLATE_VARIABLES",
            "Job error: terraform plan: exit status 1",
            "",
            "Build logs:",
            "",
            "=== Setting up (2024-01-01T00:00:00.000Z) ===",
            "[info] ",
            "",
            "=== Planning infrastructure (2024-01-01T00:00:01.000Z) ===",
            "[debug] Initializing the backend...",
            "[error] Error: Invalid value for variable",
            "",
        ].joined(separator: "\n"))
    }

    @Test("The newest logs are kept within the byte budget")
    func budget() throws {
        // Three-byte characters so the cut can land inside one.
        let text = WorkspaceBuildDebug.formatLogs(try failedBuild(), try logLines(3000) { "\($0) \(String(repeating: "│", count: 32))" })
        #expect(text.utf8.count <= WorkspaceBuildDebug.logsMaxBytes)
        #expect(text.contains("Job error: terraform plan: exit status 1"))
        #expect(text.contains("[earlier output omitted to fit the attachment size limit]"))
        #expect(!text.contains("\u{FFFD}"))
        #expect(!text.contains("[info] 0 │"))
        #expect(text.contains("[info] 2999 \(String(repeating: "│", count: 32))"))
    }

    @Test("An oversized job error is capped in the header")
    func longError() throws {
        let build = try failedBuild { $0.job.error = "summary first \(String(repeating: "│", count: WorkspaceBuildDebug.logsMaxBytes))" }
        let text = WorkspaceBuildDebug.formatLogs(build, try mockLogs())
        #expect(text.utf8.count <= WorkspaceBuildDebug.logsMaxBytes)
        #expect(text.contains("Job error: summary first │"))
        #expect(text.contains("│ (error truncated)"))
        #expect(!text.contains("\u{FFFD}"))
        #expect(text.contains("[error] Error: Invalid value for variable"))
    }

    @Test("A cut inside a character drops the whole character, at either end")
    func characterBoundaries() throws {
        #expect(WorkspaceBuildDebug.utf8Head("a│b", maxBytes: 2) == "a")
        #expect(WorkspaceBuildDebug.utf8Head("a│b", maxBytes: 4) == "a│")
        #expect(WorkspaceBuildDebug.utf8Tail("a│b", maxBytes: 2) == "b")
        #expect(WorkspaceBuildDebug.utf8Tail("a│b", maxBytes: 4) == "│b")
        #expect(WorkspaceBuildDebug.utf8Tail("🙂", maxBytes: 3) == "")
        // 8,191 bytes after the "a" end one byte into the 2,731st "│".
        let build = try failedBuild { $0.job.error = "a" + String(repeating: "│", count: 3000) }
        let text = WorkspaceBuildDebug.formatLogs(build, [])
        #expect(text.contains("Job error: a\(String(repeating: "│", count: 2730)) (error truncated)\n"))
    }

    @Test("Without an error, error code or logs, those lines are left out; an overflowed log adds the note")
    func optionalLines() throws {
        let build = try failedBuild {
            $0.job.error = ""
            $0.job.errorCode = nil
            $0.job.logsOverflowed = true
        }
        #expect(WorkspaceBuildDebug.formatLogs(build, []) == [
            "Workspace: dfraley/my-workspace",
            "Template version: v1.2.3",
            "Build: #7 (start, reason: initiator)",
            "Build status: failed",
            "Note: the build hit the provisioner log limit, so the end of the log is missing.",
            "",
            "Build logs:",
            "(no build logs were recorded)",
            "",
        ].joined(separator: "\n"))
    }
}

private let debugBuildID = "9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b"

/// Counts the loads and notes whether a load saw its task cancelled.
private final class BuildLoads: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var calls: [String] { lock.withLock { recorded } }

    func record(_ call: String) { lock.withLock { recorded.append(call) } }

    /// Waits until cancelled, then records it.
    func hang(_ name: String) async throws -> Never {
        do {
            try await Task.sleep(for: .seconds(3600))
        } catch {
            record("\(name) cancelled")
            throw error
        }
        fatalError("unreachable")
    }
}

@MainActor
@Suite("Debug with Coder Agents on the new chat page (AgentCreatePage.tsx:185-273)")
struct DebugBuildPrefillTests {
    private func fixture(
        storage: [String: String] = [:],
        build: @escaping @Sendable () async throws -> WorkspaceBuild,
        logs: @escaping @Sendable () async throws -> [ProvisionerJobLog],
        loads: BuildLoads
    ) throws -> NewChatFixture {
        try NewChatFixture(
            storage: storage,
            debugBuildID: debugBuildID,
            workspaceBuild: { id in
                loads.record("build \(id)")
                return try await build()
            },
            workspaceBuildLogs: { id in
                loads.record("logs \(id)")
                return try await logs()
            }
        )
    }

    private func draftAccess(_ fixture: NewChatFixture) -> [String] {
        fixture.storageAccess.entries.filter { $0.hasSuffix(" \(NewChatModel.draftKey)") }
    }

    @Test("Without a debug build the page has no prefill state")
    func plainPage() throws {
        #expect(try NewChatFixture().model.debugPrefill == nil)
    }

    @Test("The prompt and the logs file fill the page, upload without sending, and go out on Send")
    func prefill() async throws {
        let build = try failedBuild()
        let logs = try mockLogs()
        let loads = BuildLoads()
        let fixture = try fixture(build: { build }, logs: { logs }, loads: loads)
        let model = fixture.model
        #expect(model.debugPrefill == .loading)
        try await fixture.start()
        defer { fixture.stop() }
        // What another app shares would be replaced by the prompt.
        #expect(!model.isInputDisabled && !model.canTakeShare)
        let prefill = Task { await model.loadDebugPrefill() }
        defer { prefill.cancel() }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        #expect(model.debugPrefill == .ready)
        #expect(model.canTakeShare)
        #expect(loads.calls == ["build \(debugBuildID)", "logs \(debugBuildID)"])
        #expect(model.text == WorkspaceBuildDebug.prompt(build))
        let upload = try #require(fixture.server.uploads.first)
        #expect(fixture.server.uploads.count == 1)
        #expect(upload.name == "workspace-build-logs-dfraley-my-workspace-7.txt")
        #expect(upload.mediaType == "text/plain")
        #expect(String(decoding: upload.data, as: UTF8.self) == WorkspaceBuildDebug.formatLogs(build, logs))
        #expect(fixture.createBody == nil)
        _ = await model.send()
        let body = try #require(fixture.createBody)
        let request = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        let content = try #require(request["content"] as? [[String: String]])
        #expect(content == [["type": "text", "text": WorkspaceBuildDebug.prompt(build)], ["type": "file", "file_id": "file-1"]])
    }

    @Test("The prefill never reads or writes the stored draft, through edits and the send")
    func draftUntouched() async throws {
        let build = try failedBuild()
        let logs = try mockLogs()
        let fixture = try fixture(
            storage: [NewChatModel.draftKey: "draft the user typed earlier"],
            build: { build },
            logs: { logs },
            loads: BuildLoads()
        )
        let model = fixture.model
        try await fixture.start()
        defer { fixture.stop() }
        let prefill = Task { await model.loadDebugPrefill() }
        defer { prefill.cancel() }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        model.text += " Also check the quota."
        _ = await model.send()
        #expect(fixture.createBody != nil)
        #expect(draftAccess(fixture).isEmpty)
        #expect(fixture.storage.read(NewChatModel.draftKey) == "draft the user typed earlier")
    }

    @Test("A build that fails to load leaves the plain page with the stored draft, and no log fetch")
    func loadFailure() async throws {
        let loads = BuildLoads()
        let fixture = try fixture(
            storage: [NewChatModel.draftKey: "draft the user typed earlier"],
            build: { throw URLError(.cannotConnectToHost) },
            logs: { [] },
            loads: loads
        )
        let model = fixture.model
        try await fixture.start()
        defer { fixture.stop() }
        await model.loadDebugPrefill()
        #expect(model.debugPrefill == .loadFailed("The request failed."))
        #expect(loads.calls == ["build \(debugBuildID)"])
        #expect(model.text == "draft the user typed earlier")
        #expect(model.attachments.isEmpty)
        model.text = "What happened?"
        #expect(fixture.storage.read(NewChatModel.draftKey) == "What happened?")
        _ = await model.send()
        #expect(fixture.createBody?.contains(#""content":[{"text":"What happened?","type":"text"}]"#) == true)
        #expect(fixture.server.uploads.isEmpty)
    }

    @Test("A build that has not failed shows Nothing to debug and never fetches its logs")
    func notFailed() async throws {
        let build = try failedBuild { $0.job.status = .succeeded }
        let loads = BuildLoads()
        let fixture = try fixture(build: { build }, logs: { [] }, loads: loads)
        let model = fixture.model
        await model.loadDebugPrefill()
        #expect(model.debugPrefill == .notFailed(build))
        #expect(loads.calls == ["build \(debugBuildID)"])
        #expect(model.text.isEmpty)
    }

    @Test("Leaving the page while the build loads cancels the fetch")
    func cancelBuild() async throws {
        let loads = BuildLoads()
        let fixture = try fixture(build: { try await loads.hang("build") }, logs: { [] }, loads: loads)
        let model = fixture.model
        let prefill = Task { await model.loadDebugPrefill() }
        try await fixture.until { loads.calls == ["build \(debugBuildID)"] }
        prefill.cancel()
        await prefill.value
        #expect(loads.calls == ["build \(debugBuildID)", "build cancelled"])
        #expect(model.debugPrefill == .loading)
    }

    @Test("Leaving the page while the logs load cancels the fetch and fills nothing")
    func cancelLogs() async throws {
        let build = try failedBuild()
        let loads = BuildLoads()
        let fixture = try fixture(build: { build }, logs: { try await loads.hang("logs") }, loads: loads)
        let model = fixture.model
        let prefill = Task { await model.loadDebugPrefill() }
        try await fixture.until { loads.calls.count == 2 }
        prefill.cancel()
        await prefill.value
        #expect(loads.calls == ["build \(debugBuildID)", "logs \(debugBuildID)", "logs cancelled"])
        #expect(model.debugPrefill == .loading)
        #expect(model.text.isEmpty)
        #expect(fixture.server.uploads.isEmpty)
    }

    @Test("The logs file attaches once the organization settles")
    func attachAfterSettle() async throws {
        let build = try failedBuild()
        let fixture = try fixture(build: { build }, logs: { [] }, loads: BuildLoads())
        let model = fixture.model
        let prefill = Task { await model.loadDebugPrefill() }
        defer { prefill.cancel() }
        try await fixture.until { model.debugPrefill == .ready }
        #expect(!model.isOrganizationSettled)
        #expect(model.attachments.isEmpty)
        try await fixture.start()
        defer { fixture.stop() }
        await prefill.value
        #expect(model.attachments.count == 1)
        try await fixture.until { model.attachments.first?.isUploaded == true }
        #expect(fixture.server.uploads.count == 1)
    }

    @Test("Leaving the page before the organization settles attaches nothing")
    func cancelBeforeSettle() async throws {
        let build = try failedBuild()
        let fixture = try fixture(build: { build }, logs: { [] }, loads: BuildLoads())
        let model = fixture.model
        let prefill = Task { await model.loadDebugPrefill() }
        try await fixture.until { model.debugPrefill == .ready }
        prefill.cancel()
        await prefill.value
        try await fixture.start()
        defer { fixture.stop() }
        #expect(model.attachments.isEmpty)
        #expect(fixture.server.uploads.isEmpty)
    }
}
