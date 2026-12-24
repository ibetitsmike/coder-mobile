import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Observation
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Workspace file uploads")
struct WorkspaceUploadTests {
    /// The uploads a test holds open and settles itself.
    private actor Uploads {
        private var waiting: [CheckedContinuation<UploadChatWorkspaceFileResponse, any Error>] = []
        private(set) var progress: [@Sendable (Double) -> Void] = []
        var count: Int { progress.count }

        func run(_ report: @escaping @Sendable (Double) -> Void) async throws -> UploadChatWorkspaceFileResponse {
            progress.append(report)
            return try await withCheckedThrowingContinuation { waiting.append($0) }
        }

        func settle(_ result: Result<UploadChatWorkspaceFileResponse, any Error>) { waiting.removeFirst().resume(with: result) }
    }

    private func response() throws -> UploadChatWorkspaceFileResponse {
        try WireJSON.decoder.decode(UploadChatWorkspaceFileResponse.self, from: Data(#"""
        {"path":"/home/coder/big.zip","name":"big.zip","size":3,"media_type":"application/zip","workspace_id":"ws1"}
        """#.utf8))
    }

    @Test("An upload shows how far it is, and one that fails uploads again")
    func progressAndRetry() async throws {
        let uploads = Uploads()
        let fixture = try ComposerFixture(chat: ["workspace_id": "ws1"], uploadWorkspaceFile: { _, _, _, report in try await uploads.run(report) })
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.attach(name: "big.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        while await uploads.count < 1 { await Task.yield() }
        #expect(composer.attachments.first?.uploadedFraction == nil)
        await uploads.progress[0](0.42)
        try await fixture.until { composer.attachments.first?.uploadedFraction == 0.42 }

        await uploads.settle(.failure(APIError.http(status: 413, response: nil, body: "<html>")))
        try await fixture.until { composer.attachments.first?.isFailed == true }
        let failed = try #require(composer.attachments.first)
        #expect(failed.failure == L10n.string("composer.workspace.refusedBySize"))
        #expect(composer.canRetryAttachment(failed))

        composer.retryAttachment(failed.id)
        #expect(composer.hasActiveUploads)
        #expect(composer.attachments.first?.uploadedFraction == nil)
        // A second press while it uploads does nothing.
        composer.retryAttachment(failed.id)
        while await uploads.count < 2 { await Task.yield() }
        await uploads.settle(.success(try response()))
        try await fixture.until { composer.attachments.first?.isUploaded == true }
        #expect(await uploads.count == 2)
        #expect(composer.attachments.first?.workspaceFile?.path == "/home/coder/big.zip")
        try await fixture.until { composer.uploadRetries.isEmpty }
    }

    @Test("Cancelling an edit drops its files' uploads and retries")
    func cancelEditDropsRetry() async throws {
        let uploads = Uploads()
        let fixture = try ComposerFixture(chat: ["workspace_id": "ws1"], uploadWorkspaceFile: { _, _, _, report in try await uploads.run(report) })
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.editHistoryMessage(historyMessageID)
        composer.attach(name: "big.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        while await uploads.count < 1 { await Task.yield() }
        #expect(composer.uploadRetries.count == 1)
        composer.cancelEdit()
        #expect(composer.uploadRetries.isEmpty)
        #expect(composer.uploadTasks.isEmpty)
        await uploads.settle(.failure(CancellationError()))
    }

    @Test("A sent message drops the bytes its failed file kept for a retry")
    func sendDropsRetry() async throws {
        let fixture = try ComposerFixture(chat: ["workspace_id": "ws1"])
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.attach(name: "big.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { composer.attachments.first?.isFailed == true }
        #expect(composer.uploadRetries.count == 1)
        composer.text = "Hello"
        await composer.send()
        #expect(composer.attachments.isEmpty)
        #expect(composer.uploadRetries.isEmpty)
    }

    @MainActor
    @Observable
    final class Watched {
        var workspace: Workspace
        init(_ status: WorkspaceStatus) throws {
            workspace = try WireJSON.decoder.decode(Workspace.self, from: Fixture.data("workspace-detail", "captured-local"))
            workspace.latestBuild.status = status
            workspace.latestBuild.transition = status == .running ? .start : .stop
        }
    }

    private func start(
        _ watched: Watched,
        startWorkspace: @escaping @Sendable (String, String) async throws -> WorkspaceBuild
    ) async throws -> (ComposerFixture, LockedValue<Int>) {
        let uploads = LockedValue(0)
        let response = try response()
        let fixture = try ComposerFixture(
            chat: ["workspace_id": watched.workspace.id],
            uploadWorkspaceFile: { _, _, _, _ in uploads.withLock { $0 += 1 }; return response },
            startWorkspace: startWorkspace
        )
        fixture.conversation.buildLogs.watchedWorkspace = { watched.workspace }
        try await fixture.start()
        fixture.composer.attach(name: "big.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        return (fixture, uploads)
    }

    @Test("A file for a stopped workspace uploads by itself once the started workspace's agent connects")
    func uploadsAfterStart() async throws {
        let watched = try Watched(.stopped)
        watched.workspace.templateRequireActiveVersion = true
        watched.workspace.outdated = true
        watched.workspace.templateActiveVersionID = "active"
        var build = watched.workspace.latestBuild
        build.id = "started"
        build.buildNumber += 1
        build.transition = .start
        build.status = .starting
        let started = build
        let versions = LockedValue<[String]>([])
        let (fixture, uploads) = try await start(watched) { _, version in versions.withLock { $0.append(version) }; return started }
        defer { fixture.stop() }
        let composer = fixture.composer
        try await fixture.until { composer.attachments.first?.status == .workspaceStopped(error: nil, updates: true) }
        #expect(!composer.hasActiveUploads)

        await composer.workspaceStart.start()?.value
        #expect(versions.value == ["active"])
        // The watch still shows the old build.
        #expect(composer.workspaceStart.readiness == .starting)
        try await fixture.until { composer.attachments.first?.status == .waitingForWorkspace }
        #expect(composer.hasActiveUploads)

        build.status = .running
        watched.workspace.latestBuild = build
        watched.workspace.setAgents(.connecting)
        #expect(composer.workspaceStart.readiness == .starting)
        #expect(uploads.value == 0)
        watched.workspace.setAgents(.connected)
        try await fixture.until { composer.attachments.first?.isUploaded == true }
        #expect(uploads.value == 1)
    }

    @Test("A start that fails shows why and offers the start again")
    func startFails() async throws {
        let watched = try Watched(.stopped)
        var build = watched.workspace.latestBuild
        build.id = "started"
        build.buildNumber += 1
        build.transition = .start
        let started = build
        let refuses = LockedValue(true)
        let envelope = try WireJSON.decoder.decode(APIErrorResponse.self, from: Data(#"{"message":"No quota."}"#.utf8))
        let (fixture, uploads) = try await start(watched) { _, _ in
            if refuses.value { throw APIError.http(status: 403, response: envelope, body: nil) }
            return started
        }
        defer { fixture.stop() }
        let composer = fixture.composer
        try await fixture.until { composer.attachments.first?.needsWorkspaceStart == true }
        await composer.workspaceStart.start()?.value
        try await fixture.until { composer.attachments.first?.status == .workspaceStopped(error: "No quota.", updates: false) }

        refuses.value = false
        await composer.workspaceStart.start()?.value
        build.status = .failed
        build.job.error = "terraform apply failed"
        watched.workspace.latestBuild = build
        try await fixture.until { composer.attachments.first?.status == .workspaceStopped(error: "terraform apply failed", updates: false) }
        #expect(uploads.value == 0)
    }

    @Test("A send leaves out a file whose workspace is stopped, and the file never uploads")
    func stoppedFileIsSkipped() async throws {
        let watched = try Watched(.stopped)
        let (fixture, uploads) = try await start(watched) { _, _ in throw CancellationError() }
        defer { fixture.stop() }
        let composer = fixture.composer
        try await fixture.until { composer.attachments.first?.needsWorkspaceStart == true }
        #expect(!composer.canRetryAttachment(try #require(composer.attachments.first)))
        composer.text = "Hello"
        await composer.send()
        #expect(composer.attachments.isEmpty)
        #expect(composer.uploadTasks.isEmpty)
        #expect(composer.notice?.text == L10n.format("composer.workspaceFilesSkipped.one", 1))
        watched.workspace.latestBuild.status = .running
        watched.workspace.setAgents(.connected)
        for _ in 0..<50 { await Task.yield() }
        #expect(uploads.value == 0)
    }

    @Test("A refused size and a dropped connection have their own message; the server's own words win")
    func errors() throws {
        #expect(workspaceUploadError(APIError.http(status: 413, response: nil, body: nil)) == L10n.string("composer.workspace.refusedBySize"))
        for code in [NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut] {
            #expect(workspaceUploadError(APIError.transport(code: code, description: "x")) == L10n.string("composer.workspace.connectionLost"))
        }
        let envelope = try WireJSON.decoder.decode(APIErrorResponse.self, from: Data(#"{"message":"Too big here."}"#.utf8))
        #expect(workspaceUploadError(APIError.http(status: 413, response: envelope, body: nil)) == "Too big here.")
    }

    @Test("Progress reports each whole percent once")
    func percent() {
        let reports = LockedValue<[Double]>([])
        let report = uploadPercentReporter(total: 1000) { fraction in reports.withLock { $0.append(fraction) } }
        for bytes: Int64 in [1, 5, 10, 14, 500, 1000] { report(bytes) }
        #expect(reports.value == [0, 0.01, 0.5, 1])
    }

    @Test("A mapped copy keeps its bytes when the picked file changes or goes away")
    func mappedCopyOutlivesFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
        try Data("picked".utf8).write(to: url)
        let data = try mappedCopy(of: url)
        try FileManager.default.removeItem(at: url)
        #expect(data == Data("picked".utf8))
    }
}

extension Workspace {
    mutating func setAgents(_ status: WorkspaceAgentStatus) {
        for resource in latestBuild.resources.indices {
            for agent in (latestBuild.resources[resource].agents ?? []).indices {
                latestBuild.resources[resource].agents?[agent].status = status
            }
        }
    }
}
