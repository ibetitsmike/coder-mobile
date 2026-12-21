import CoderTestSupport
import DesignKit
import MarkdownKit
import SwiftUI
import Testing
import UIKit
@testable import ConversationFeature

@MainActor
private func descendants(of view: UIView) -> [UIView] {
    [view] + view.subviews.flatMap { descendants(of: $0) }
}

@MainActor
@Suite("Transcript end gap")
struct TranscriptEndGapTests {
    @Test("The thread stays centered and ends 24 pt above the composer", arguments: [(390, 390), (1200, 752)])
    func threadLayout(width: Int, rowWidth: Int) async throws {
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        let content = TranscriptContent(
            transcript: replay.transcript, context: ToolPresentationContext(), editedMessageID: nil,
            isFetchingOlder: false, hasFetchOlderError: false, layout: width == 390 ? .compact : .regular
        )
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: CGFloat(width), height: 844))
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
        let view = try #require(collectionView)
        view.layoutIfNeeded()
        let last = try #require(view.layoutAttributesForItem(at: IndexPath(item: view.numberOfItems(inSection: 0) - 1, section: 0)))
        #expect(last.frame.width == CGFloat(rowWidth))
        #expect(last.frame.midX == view.bounds.midX)
        #expect(view.contentSize.height - last.frame.maxY == 24)
        withExtendedLifetime(window) {}
    }
}
