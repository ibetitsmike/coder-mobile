import CoderTestSupport
import MarkdownKit
import SwiftUI
import Testing
import UIKit
@testable import ConversationFeature

@MainActor
private func descendants(of view: UIView) -> [UIView] {
    [view] + view.subviews.flatMap { descendants(of: $0) }
}

/// A screenshot row is sized from the image header, so the thumbnail
/// decoding later does not change any row height or move the content.
@MainActor
@Suite("Transcript tool image height", .serialized)
struct TranscriptToolImageHeightTests {
    private let chat = fixtureChatID

    private func message(_ id: Int, role: String, _ content: String) -> String {
        #"{"type":"message","chat_id":"\#(chat)","message":{"id":\#(id),"chat_id":"\#(chat)","created_at":"2026-11-23T10:00:00Z","role":"\#(role)","content":[\#(content)]}}"#
    }

    /// A 2560 by 1600 noise PNG, slow enough to decode that the first
    /// layout happens before its thumbnail exists.
    private func screenshot() -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var seed: UInt64 = 7
        return UIGraphicsImageRenderer(size: CGSize(width: 2560, height: 1600), format: format).pngData { context in
            for y in stride(from: 0, to: 1600, by: 4) {
                for x in stride(from: 0, to: 2560, by: 4) {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    UIColor(white: CGFloat(seed >> 56) / 255, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }.base64EncodedString()
    }

    private struct Layout: Equatable {
        var heights: [CGFloat]
        var contentHeight: CGFloat
        var offset: CGFloat
    }

    private func layout(_ collectionView: UICollectionView) -> Layout {
        collectionView.layoutIfNeeded()
        let count = collectionView.numberOfItems(inSection: 0)
        let heights = (0..<count).map {
            collectionView.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.size.height ?? -1
        }
        return Layout(heights: heights, contentHeight: collectionView.contentSize.height, offset: collectionView.contentOffset.y)
    }

    private struct Hosted {
        let window: UIWindow
        let collectionView: UICollectionView
        let key: String
    }

    private func host(width: CGFloat) async throws -> Hosted {
        ToolImageThumbnails.shared.removeAll()
        let base64 = screenshot()
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        replay.feed(json: "[" + [
            message(9001, role: "assistant", #"{"type":"tool-call","tool_call_id":"shot9","tool_name":"computer","args":{"action":"screenshot"}}"#),
            message(9002, role: "tool", #"{"type":"tool-result","tool_call_id":"shot9","tool_name":"computer","result":[{"type":"image","data":"\#(base64)","mime_type":"image/png"}]}"#),
            message(9003, role: "assistant", #"{"type":"text","text":"The login form is centered."}"#),
        ].joined(separator: ",") + "]")
        // The screenshot is a step, so it shows only in an open block.
        var transcript = replay.transcript
        transcript.resolveItems(liveBlockKeys: LiveBlockKeys(), expandedBlocks: [:], expandsByDefault: true)
        let content = TranscriptContent(
            transcript: transcript, context: ToolPresentationContext(), editedMessageID: nil,
            isFetchingOlder: false, hasFetchOlderError: false
        )
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: width, height: 844))
        let host = UIHostingController(rootView: TranscriptCollection(
            content: content, controller: TranscriptController(), topSafeArea: 0, bottomSafeArea: 0,
            composer: nil, attachments: nil, buildLogs: nil, markdownImages: nil,
            portForward: MarkdownPortForward(), onNearTop: {}, onRetryOlder: {}, onSetBlockExpanded: { _, _ in }
        ))
        window.rootViewController = host
        window.makeKeyAndVisible()
        var collectionView: UICollectionView? { descendants(of: host.view).lazy.compactMap { $0 as? UICollectionView }.first }
        let deadline = ContinuousClock.now + .seconds(5)
        while (collectionView?.numberOfItems(inSection: 0) ?? 0) == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        return Hosted(window: window, collectionView: try #require(collectionView), key: "shot9#\(base64.utf8.count)")
    }

    /// Waits up to five seconds for `condition`.
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("The row keeps its height and the transcript its offset when the thumbnail lands")
    func heightStable() async throws {
        let hosted = try await host(width: 390)
        let before = layout(hosted.collectionView)
        #expect(ToolImageThumbnails.shared.entry(for: hosted.key) == nil, "the thumbnail landed before the first layout")
        try await wait { ToolImageThumbnails.shared.entry(for: hosted.key) != nil }
        #expect(ToolImageThumbnails.shared.entry(for: hosted.key) != nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(layout(hosted.collectionView) == before)
        withExtendedLifetime(hosted.window) {}
    }

    @Test("A wider window draws the thumbnail again at the new width, keeping one")
    func widthChange() async throws {
        let hosted = try await host(width: 390)
        try await wait { ToolImageThumbnails.shared.entry(for: hosted.key) != nil }
        let narrow = try #require(ToolImageThumbnails.shared.entry(for: hosted.key))
        hosted.window.frame = CGRect(x: 0, y: 0, width: 744, height: 844)
        try await wait { (ToolImageThumbnails.shared.entry(for: hosted.key)?.maxPixelSize ?? 0) > narrow.maxPixelSize }
        let wide = try #require(ToolImageThumbnails.shared.entry(for: hosted.key))
        #expect(wide.maxPixelSize > narrow.maxPixelSize)
        #expect(ToolImageThumbnails.shared.totalCost == ToolImageThumbnails.cost(of: wide.image))
        withExtendedLifetime(hosted.window) {}
    }
}
