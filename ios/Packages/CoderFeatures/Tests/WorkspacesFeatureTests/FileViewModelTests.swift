import Foundation
import Testing
@testable import WorkspacesFeature

private let previewNonce = "0123456789abcdef"
private let previewReady = "0123456789abcdef ready L3Jvb3Q= L3dvcmsvYWdlbnQ= ZmFsc2U=\n"

private func previewRequests(_ server: FakeFileServer) -> [String] {
    server.sent.filter { $0.hasPrefix("\(previewNonce)-") }
}

@MainActor
private func preview(
    _ name: String,
    files: WorkspaceFiles,
    link: Bool = false,
    size: Int64 = 0
) -> FileViewModel {
    let entry = FileEntry(
        name: Data(name.utf8), kind: .file, isLink: link, size: size,
        modified: Date(timeIntervalSince1970: 1)
    )
    return FileViewModel(
        path: Data("/work/\(name)".utf8), entry: entry, files: files
    )
}

private func makePreviewServer(
    data: Data,
    size: Int64? = nil,
    link: Bool = false,
    targetSize: Int64? = nil,
    end: FileEnd = .ok
) -> FakeFileServer {
    FakeFileServer(nonce: previewNonce) { _, request in
        switch request[1] {
        case "at":
            if end != .ok { return previewEnding(request, end) }
            return previewAtResponse(
                request, size: size ?? Int64(data.count), link: link, targetSize: targetSize
            )
        case "read":
            return previewReadResponse(request, data: data)
        default:
            return []
        }
    }
}

private func previewEnding(_ request: [String], _ end: FileEnd) -> [String] {
    ["\(request[0]) end \(end.rawValue) "]
}

private func previewAtResponse(
    _ request: [String],
    size: Int64,
    link: Bool,
    targetSize: Int64?
) -> [String] {
    guard let path = Data(base64Encoded: request[2]) else { return [] }
    var names = path
    names.append(0)
    let stats = "81a4 \(size) 1\n"
    var lines = [
        "\(request[0]) names \(names.base64EncodedString())",
        "\(request[0]) kinds \(link ? "F" : "f")",
        "\(request[0]) stats \(Data(stats.utf8).base64EncodedString())",
    ]
    if let targetSize {
        let target = "81a4 \(targetSize) 1\n"
        lines.append("\(request[0]) target \(Data(target.utf8).base64EncodedString())")
    }
    lines.append("\(request[0]) end ok ")
    return lines
}

private func previewReadResponse(_ request: [String], data: Data) -> [String] {
    ["\(request[0]) data \(data.base64EncodedString())", "\(request[0]) end ok "]
}


private func startPreviewServer(_ server: FakeFileServer, connection: Int = 1) async throws {
    let connected = await server.wait { server.connectionCount >= connection }
    try #require(connected)
    server.open()
    server.send("\(previewNonce) load\n")
    server.send(previewReady)
}

private func waitForPreviewRequests(_ server: FakeFileServer, _ count: Int) async throws {
    let arrived = await server.wait { previewRequests(server).count >= count }
    try #require(arrived)
}

@MainActor
@Suite("File previews")
struct FileViewModelTests {
    private func files(_ server: FakeFileServer) -> WorkspaceFiles {
        WorkspaceFiles {
            FileSession(
                connector: server.connector, agentID: "agent", script: Data("script".utf8),
                nonce: previewNonce
            )
        }
    }

    @Test func brokenImageBytesHaveNoPreview() async throws {
        let server = makePreviewServer(data: Data([0, 1, 2, 3]))
        let files = files(server)
        let file = preview("a.PNG", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .none?: break
        default: Issue.record("Expected no preview for broken image bytes")
        }
        #expect(file.failure == nil)
        await files.close()
    }

    @Test func leadingDotMakesPNGNameText() async throws {
        let server = makePreviewServer(data: Data("plain".utf8))
        let files = files(server)
        let file = preview(".png", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .text(let text)?:
            #expect(text == FileText(parts: ["plain"], source: "plain"))
        default:
            Issue.record("Expected text for a leading-dot name")
        }
        await files.close()
    }

    @Test func nameWithoutEndingIsText() async throws {
        let server = makePreviewServer(data: Data("read me".utf8))
        let files = files(server)
        let file = preview("README", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .text(let text)?:
            #expect(text == FileText(parts: ["read me"], source: "read me"))
        default:
            Issue.record("Expected text for README")
        }
        await files.close()
    }

    @Test func markdownEndingUsesMarkdownPreview() async throws {
        let server = makePreviewServer(data: Data("# Title\n".utf8))
        let files = files(server)
        let file = preview("a.md", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .markdown(let text)?:
            #expect(text == "# Title\n")
        default:
            Issue.record("Expected Markdown preview")
        }
        await files.close()
    }

    @Test func zeroByteMakesTextBinary() async throws {
        let server = makePreviewServer(data: Data([65, 0, 66]))
        let files = files(server)
        let file = preview("a.txt", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .none?: break
        default: Issue.record("Expected no preview for binary text")
        }
        await files.close()
    }

    @Test func largeEntryFailsWithoutARequest() async {
        let server = makePreviewServer(data: Data())
        let files = files(server)
        let file = preview(
            "big.txt", files: files, size: Int64(FileViewModel.limit) + 1
        )
        await file.load()
        #expect((file.failure as? WorkspaceFilesError) == .tooLarge)
        #expect(file.preview == nil)
        #expect(server.connectionCount == 0)
        #expect(previewRequests(server).isEmpty)
        await files.close()
    }

    @Test func largeLinkTargetFailsAtStat() async throws {
        let server = makePreviewServer(
            data: Data(), link: true, targetSize: Int64(FileViewModel.limit) + 1
        )
        let files = files(server)
        let file = preview("alias.txt", files: files, link: true, size: 1)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        #expect((file.failure as? WorkspaceFilesError) == .tooLarge)
        #expect(previewRequests(server).count == 1)
        await files.close()
    }

    @Test func goneFailureCanBeRetried() async throws {
        let server = makePreviewServer(data: Data("ok".utf8), end: .gone)
        let files = files(server)
        let file = preview("gone.txt", files: files)
        let first = Task { await file.load() }
        try await startPreviewServer(server)
        await first.value
        #expect((file.failure as? FileFailure)?.end == .gone)

        server.setResponder { _, request in
            switch request[1] {
            case "at":
                return previewAtResponse(request, size: 2, link: false, targetSize: nil)
            case "read":
                return previewReadResponse(request, data: Data("ok".utf8))
            default:
                return []
            }
        }
        server.holdAnswers()
        let second = Task { await file.load() }
        try await waitForPreviewRequests(server, 2)
        #expect(file.failure == nil)
        server.releaseAnswers()
        await second.value
        switch file.preview {
        case .text(let text)?:
            #expect(text == FileText(parts: ["ok"], source: "ok"))
        default:
            Issue.record("Expected text after retry")
        }
        #expect(file.failure == nil)
        await files.close()
    }
    @Test func textPartsPreserveLineBreaksWhenJoined() async throws {
        let content = (0..<450).map { "line \($0)" }.joined(separator: "\n")
        let server = makePreviewServer(data: Data(content.utf8))
        let files = files(server)
        let file = preview("lines.txt", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .text(let text)?:
            #expect(text.parts.count == 3)
            #expect(text.parts.joined(separator: "\n") == content)
            #expect(text.source == content)
        default:
            Issue.record("Expected text parts")
        }
        await files.close()
    }

    @Test func windowsLineEndsMakeThreeParts() async throws {
        let content = (0..<450).map { "line \($0)\r\n" }.joined()
        let server = makePreviewServer(data: Data(content.utf8))
        let files = files(server)
        let file = preview("lines.txt", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .text(let text)?:
            #expect(text.parts.count == 3)
            #expect(text.source == content)
        default:
            Issue.record("Expected Windows text parts")
        }
        await files.close()
    }

    @Test func largeTextHasPartsWithoutSource() async throws {
        let content = String(repeating: "x", count: 17_000)
        let server = makePreviewServer(data: Data(content.utf8))
        let files = files(server)
        let file = preview("large.txt", files: files)
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        await load.value
        switch file.preview {
        case .text(let text)?:
            #expect(text.parts.count == 2)
            #expect(text.parts.joined() == content)
            #expect(text.source == nil)
        default:
            Issue.record("Expected large text parts")
        }
        await files.close()
    }

    @Test func leaveDuringFileLoadAndComeBackLoadsIt() async throws {
        let server = makePreviewServer(data: Data("ok".utf8))
        let files = files(server)
        let file = preview("file.txt", files: files)
        let changes = FileChanges {
            FileSession(
                connector: server.connector, agentID: "agent", script: Data("script".utf8),
                nonce: previewNonce
            )
        }
        let model = FilesModel(
            title: "Files", files: files, changes: changes,
            workspaceID: "workspace", agentID: "agent", agentName: "agent",
            otherWorkspaceName: nil,
            findBlock: { _ in nil }
        )
        model.path = [.file(file)]
        server.holdAnswers()
        let load = Task { await file.load() }
        try await startPreviewServer(server)
        try await waitForPreviewRequests(server, 1)
        await model.leave()
        await load.value
        server.releaseAnswers()
        model.comeBack()
        try await startPreviewServer(server, connection: 2)
        await until { file.preview != nil }
        #expect(file.failure == nil)
        switch file.preview {
        case .text(let text)?:
            #expect(text.source == "ok")
        default:
            Issue.record("Expected reloaded text")
        }
        await files.close()
    }

}
