import CoderTestSupport
import MarkdownKit
import SwiftUI
import Testing
import UIKit
@testable import ConversationFeature

@MainActor
@Observable
private final class ContentBox {
    var content: TranscriptContent
    init(_ content: TranscriptContent) { self.content = content }
}

private struct TranscriptHost: View {
    let box: ContentBox
    let controller: TranscriptController
    let portForward: MarkdownPortForward

    var body: some View {
        TranscriptCollection(
            content: box.content, controller: controller, topSafeArea: 0, bottomSafeArea: 0,
            composer: nil, attachments: nil, buildLogs: nil, markdownImages: nil,
            portForward: portForward, onNearTop: {}, onRetryOlder: {}, onSetBlockExpanded: { _, _ in }
        )
    }
}

@MainActor
private func descendants(of view: UIView) -> [UIView] {
    [view] + view.subviews.flatMap { descendants(of: $0) }
}

/// The persisted answer replacing the streaming one at turn end removes
/// its row. On 9c1c879 a text selection in that row was resigned inside
/// SwiftUI's update and the app spun forever.
@MainActor
@Suite("Transcript first responder in a removed row", .serialized)
struct TranscriptSelectionRemovalTests {
    private let chat = fixtureChatID

    private func textPart(_ text: String) -> String {
        #"{"type":"message_part","chat_id":"\#(chat)","message_part":{"role":"assistant","part":{"type":"text","text":"\#(text)"}}}"#
    }

    private func message(_ id: Int, role: String, _ text: String) -> String {
        #"{"type":"message","chat_id":"\#(chat)","message":{"id":\#(id),"chat_id":"\#(chat)","created_at":"2026-11-23T10:00:00Z","role":"\#(role)","content":[{"type":"text","text":"\#(text)"}]}}"#
    }

    /// Suspends the test, up to five seconds, until `condition` holds, so
    /// the main queue and run loop serve SwiftUI and the transcript. A
    /// nested run loop would not drain the main queue, and a full test run
    /// can delay SwiftUI's passes.
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private final class Harness {
        let replay: Replay
        let box: ContentBox
        let window: UIWindow
        let collectionView: UICollectionView

        @MainActor
        init(replay: Replay, box: ContentBox, window: UIWindow, collectionView: UICollectionView) {
            self.replay = replay
            self.box = box
            self.window = window
            self.collectionView = collectionView
        }

        @MainActor
        var rowIDs: [String] {
            (collectionView.dataSource as? UICollectionViewDiffableDataSource<Int, String>)?
                .snapshot().itemIdentifiers ?? []
        }

        @MainActor
        func feed(_ json: String) {
            replay.feed(json: "[\(json)]")
            box.content = Self.content(replay)
        }

        /// The transcript's controller, fed directly so a test controls
        /// when each apply happens.
        @MainActor
        var controller: TranscriptViewController? { collectionView.delegate as? TranscriptViewController }

        /// Content after `json`, without SwiftUI applying it.
        @MainActor
        func next(_ json: String) -> TranscriptContent {
            replay.feed(json: "[\(json)]")
            return Self.content(replay)
        }

        @MainActor
        static func content(_ replay: Replay) -> TranscriptContent {
            TranscriptContent(
                transcript: replay.transcript, context: ToolPresentationContext(), editedMessageID: nil,
                isFetchingOlder: false, hasFetchOlderError: false
            )
        }

        @MainActor
        var selections: [UIView] {
            descendants(of: collectionView).filter {
                String(describing: type(of: $0)).contains("TextSelectionInteractionView")
            }
        }

        /// The item a view sits in.
        @MainActor
        func item(of view: UIView) -> Int? {
            var current: UIView? = view
            while let candidate = current, !(candidate is UICollectionViewCell) { current = candidate.superview }
            return (current as? UICollectionViewCell).flatMap { collectionView.indexPath(for: $0)?.item }
        }

        /// The selectable text in the streaming answer, the last row.
        @MainActor
        var streamingSelection: UIView? {
            let last = collectionView.numberOfItems(inSection: 0) - 1
            return selections.first { item(of: $0) == last }
        }

        /// Selectable text in an earlier row.
        @MainActor
        var earlierSelection: UIView? {
            let last = collectionView.numberOfItems(inSection: 0) - 1
            return selections.first { item(of: $0).map { $0 < last } ?? false }
        }
    }

    /// A streaming answer, hosted the way the conversation hosts it.
    private func streaming() async throws -> Harness {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        replay.feed(json: #"[{"type":"status","chat_id":"\#(chat)","status":{"status":"running"}},\#(textPart("Each provisioner daemon opens a stream."))]"#)
        let box = ContentBox(Harness.content(replay))
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: TranscriptHost(
            box: box, controller: TranscriptController(), portForward: MarkdownPortForward()
        ))
        window.rootViewController = host
        window.makeKeyAndVisible()
        var collectionView: UICollectionView? { descendants(of: host.view).lazy.compactMap { $0 as? UICollectionView }.first }
        try await wait { collectionView.map { $0.numberOfItems(inSection: 0) > 0 } ?? false }
        let harness = Harness(replay: replay, box: box, window: window, collectionView: try #require(collectionView))
        try await wait { harness.streamingSelection != nil && harness.earlierSelection != nil }
        return harness
    }

    private let liveRow = "live-assistant"

    private var persistedAnswer: String {
        message(9001, role: "assistant", "Each provisioner daemon opens a stream.")
    }

    @Test("The turn ending under a selection in the streaming answer resigns it and shows the persisted answer")
    func turnEndWithSelection() async throws {
        let harness = try await streaming()
        let selection = try #require(harness.streamingSelection)
        #expect(selection.becomeFirstResponder())
        let rowsBefore = harness.collectionView.numberOfItems(inSection: 0)

        harness.feed(persistedAnswer)
        try await wait { !harness.rowIDs.contains(liveRow) }

        #expect(!selection.isFirstResponder)
        #expect(harness.collectionView.numberOfItems(inSection: 0) == rowsBefore)
        withExtendedLifetime(harness.window) {}
    }

    @Test("The removal waits for the next main queue turn, and content that arrives meanwhile is what shows")
    func latestContentWins() async throws {
        let harness = try await streaming()
        let controller = try #require(harness.controller)
        let selection = try #require(harness.streamingSelection)
        #expect(selection.becomeFirstResponder())
        let rowsBefore = harness.collectionView.numberOfItems(inSection: 0)

        controller.apply(harness.next(persistedAnswer))
        controller.apply(harness.next(message(9002, role: "user", "And canceled jobs?")))

        #expect(selection.isFirstResponder)
        #expect(harness.collectionView.numberOfItems(inSection: 0) == rowsBefore)
        try await wait { !harness.rowIDs.contains(liveRow) }
        #expect(!selection.isFirstResponder)
        #expect(harness.collectionView.numberOfItems(inSection: 0) == rowsBefore + 1)
        withExtendedLifetime(harness.window) {}
    }

    @Test("A selection in a row the turn end keeps stays selected")
    func selectionInKeptRow() async throws {
        let harness = try await streaming()
        let selection = try #require(harness.earlierSelection)
        #expect(selection.becomeFirstResponder())

        harness.feed(persistedAnswer)
        try await wait { !harness.rowIDs.contains(liveRow) }

        #expect(!harness.rowIDs.contains(liveRow))
        #expect(selection.isFirstResponder)
        withExtendedLifetime(harness.window) {}
    }

    @Test("A focused composer outside the transcript keeps focus, and the turn end applies at once")
    func composerKeepsFocus() async throws {
        let harness = try await streaming()
        let controller = try #require(harness.controller)
        let composer = UITextField(frame: CGRect(x: 0, y: 800, width: 390, height: 44))
        harness.window.addSubview(composer)
        #expect(composer.becomeFirstResponder())
        let rowsBefore = harness.collectionView.numberOfItems(inSection: 0)

        controller.apply(harness.next(persistedAnswer))
        controller.apply(harness.next(message(9002, role: "user", "And canceled jobs?")))

        #expect(harness.collectionView.numberOfItems(inSection: 0) == rowsBefore + 1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(composer.isFirstResponder)
        withExtendedLifetime(harness.window) {}
    }
}
