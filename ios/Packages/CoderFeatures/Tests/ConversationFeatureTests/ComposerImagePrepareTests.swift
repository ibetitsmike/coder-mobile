import CoderModels
import Foundation
import Testing
import UIKit
@testable import ConversationFeature

/// A prepare step that waits until its gate opens, then hands back bytes
/// named after the file, as a conversion would.
private struct Gate {
    let stream: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream<Void>.makeStream() }

    func open() { continuation.yield() }

    func prepare(_ name: String, returns: Bool = true) -> @Sendable () async -> PreparedAttachment? {
        let stream = stream
        return {
            for await _ in stream { break }
            guard returns else { return nil }
            let data = Data("converted \(name)".utf8)
            return PreparedAttachment(data: data, previewData: Data([1, 2, 3])) { _ in AttachmentBytes(data: data) }
        }
    }
}

@MainActor
@Suite("Composer images prepared off the main thread")
struct ComposerImagePrepareTests {
    @Test("An image goes through the prepare step with a thumbnail; other files are handed at once")
    func handedImage() async throws {
        var prepares: [(String, @Sendable () async -> PreparedAttachment?)] = []
        var handed: [String] = []
        let handler = AttachHandler(
            attach: { name, _, _, _, _, _ in handed.append(name) },
            attachPreparing: { name, _, prepare in prepares.append((name, prepare)) }
        )
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        } as Data?)
        handAttachment(png, name: "shot.png", mediaType: "image/png", to: handler)
        handAttachment(Data("a".utf8), name: "notes.txt", mediaType: "text/plain", to: handler)
        #expect(handed == ["notes.txt"])
        #expect(prepares.map(\.0) == ["shot.png"])
        let prepared = try #require(await prepares[0].1())
        #expect(prepared.data == png)
        let preview = try #require(prepared.previewData.flatMap(UIImage.init(data:)))
        #expect(max(preview.size.width * preview.scale, preview.size.height * preview.scale) <= 120)
    }

    @Test("Several images keep the order picked whatever order they finish in, block a send while they process, and send their converted bytes")
    func newChatOrderAndSend() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let names = ["a.jpg", "b.jpg", "c.jpg"]
        let gates = names.map { _ in Gate() }
        for (name, gate) in zip(names, gates) {
            model.attach(name: name, mediaType: "image/jpeg", preparing: gate.prepare(name))
        }
        model.text = "Go"
        #expect(model.attachments.map(\.name) == names)
        #expect(model.attachments.allSatisfy { $0.status == .processing })
        #expect(model.hasActiveUploads)
        #expect(!model.canSend)

        for gate in gates.reversed() {
            gate.open()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await fixture.until { model.attachments.allSatisfy(\.isUploaded) }
        #expect(model.attachments.map(\.name) == names)
        #expect(model.attachments.allSatisfy { $0.previewData == Data([1, 2, 3]) })
        #expect(model.canSend)
        _ = await model.send()
        #expect(Set(fixture.server.uploads.map(\.data)) == Set(names.map { Data("converted \($0)".utf8) }))
        #expect(fixture.createBody?.contains(#""file_id":"file-1""#) == true)
    }

    @Test("Removing an image while it converts drops it, and it never uploads")
    func newChatRemoveWhilePreparing() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let kept = Gate()
        let removed = Gate()
        model.attach(name: "kept.jpg", mediaType: "image/jpeg", preparing: kept.prepare("kept.jpg"))
        model.attach(name: "removed.jpg", mediaType: "image/jpeg", preparing: removed.prepare("removed.jpg"))
        model.removeAttachment(try #require(model.attachments.last?.id))
        removed.open()
        kept.open()
        try await fixture.until { model.attachments.first?.isUploaded == true }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.attachments.map(\.name) == ["kept.jpg"])
        #expect(fixture.server.uploads.map(\.name) == ["kept.jpg"])
    }

    @Test("A prepare step that fails, like an unreadable photo, drops its chip")
    func newChatPrepareFails() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let gate = Gate()
        model.attach(name: "broken.jpg", mediaType: "image/jpeg", preparing: gate.prepare("broken.jpg", returns: false))
        #expect(model.attachments.count == 1)
        gate.open()
        try await fixture.until { model.attachments.isEmpty }
        #expect(fixture.server.uploads.isEmpty)
    }

    @Test("The open chat's composer keeps the order, warns on a send while an image processes, and drops a removed one")
    func composerOrderAndRemoval() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        let first = Gate()
        let second = Gate()
        let third = Gate()
        composer.attach(name: "1.jpg", mediaType: "image/jpeg", preparing: first.prepare("1.jpg"))
        composer.attach(name: "2.jpg", mediaType: "image/jpeg", preparing: second.prepare("2.jpg"))
        composer.attach(name: "3.jpg", mediaType: "image/jpeg", preparing: third.prepare("3.jpg"))
        composer.text = "Look"
        composer.submit(busyBehavior: nil)
        #expect(composer.notice?.text == "Wait for file uploads to finish before sending.")
        composer.removeAttachment(try #require(composer.attachments.first { $0.name == "2.jpg" }?.id))
        third.open()
        second.open()
        first.open()
        try await fixture.until { composer.attachments.allSatisfy { !($0.status == .processing) } }
        try await Task.sleep(for: .milliseconds(50))
        #expect(composer.attachments.map(\.name) == ["1.jpg", "3.jpg"])
        #expect(composer.attachments.allSatisfy { $0.previewData == Data([1, 2, 3]) })
    }

    @Test("An image type the chat does not take goes to the workspace, or is refused at once without one")
    func composerWorkspaceImage() async throws {
        let withWorkspace = try ComposerFixture()
        try await withWorkspace.start()
        defer { withWorkspace.stop() }
        withWorkspace.composer.attach(name: "scan.tiff", mediaType: "image/tiff", preparing: Gate().prepare("scan.tiff"))
        #expect(withWorkspace.composer.attachments.map(\.route) == [.workspace])
        #expect(withWorkspace.composer.attachments.map(\.status) == [.processing])

        let without = try ComposerFixture(chat: ["workspace_id": NSNull()])
        try await without.start()
        defer { without.stop() }
        without.composer.attach(name: "scan.tiff", mediaType: "image/tiff", preparing: Gate().prepare("scan.tiff"))
        #expect(without.composer.attachments.isEmpty)
        #expect(without.composer.notice?.text == "This file type is uploaded into the chat's workspace. Attach a running workspace to the chat, then try again.")
    }
}
