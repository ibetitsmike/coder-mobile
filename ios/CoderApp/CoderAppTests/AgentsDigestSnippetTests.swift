import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite("Check My Agents snippet width")
struct AgentsDigestSnippetTests {
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5]

    private func fitted(_ view: some View, width: CGFloat) -> CGSize {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    @Test(arguments: sizes)
    func fitsNarrowProposalsAndCapsScreenWidthProposals(size: DynamicTypeSize) {
        let snippet = AgentsDigestSnippet(digest: AgentsDigestHarness.digest(many: true)).dynamicTypeSize(size)
        for width: CGFloat in [260, 300, 320, 350, 390, 466, 1024] {
            #expect(fitted(snippet, width: width).width == min(width, 320))
        }
    }

    @Test(arguments: sizes)
    func longTitlesDoNotWidenItWithNoWidthOffered(size: DynamicTypeSize) {
        let snippet = AgentsDigestSnippet(digest: AgentsDigestHarness.digest(many: true))
            .dynamicTypeSize(size)
            .fixedSize(horizontal: true, vertical: false)
        #expect(fitted(snippet, width: 350).width == 320)
    }

    @Test(arguments: sizes)
    func foldingDoesNotChangeTheMeasuredHeight(size: DynamicTypeSize) {
        let snippet = AgentsDigestSnippet(digest: AgentsDigestHarness.digest(many: true)).dynamicTypeSize(size)
        #expect(fitted(snippet, width: 350) == fitted(snippet, width: 466))
    }

    @Test func hiddenNamesLeaveOnlyTheOpenAction() {
        let snippet = AgentsDigestSnippet(digest: nil).dynamicTypeSize(.large)
        let bounds = fitted(snippet, width: 466)
        #expect(bounds.width <= 320)
        #expect((44...70).contains(bounds.height))
    }
}
