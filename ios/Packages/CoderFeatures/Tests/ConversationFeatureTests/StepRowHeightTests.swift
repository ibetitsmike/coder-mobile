@testable import ConversationFeature
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Open steps card rows")
struct StepRowHeightTests {
    private func height(_ view: some View, insideReceipt: Bool) -> CGFloat {
        UIHostingController(rootView: view.environment(\.insideReceipt, insideReceipt).environment(\.dynamicTypeSize, .large))
            .sizeThatFits(in: CGSize(width: 360, height: CGFloat.greatestFiniteMagnitude)).height
    }

    @Test("Thoughts and calls are one tight list; a call outside it keeps its 44 pt header")
    func rows() {
        let call = ToolCardView(presentation: ToolPresentation(icon: "wrench", label: "Ran ls", errorMessage: "", status: .completed, isError: false))
        let thought = ThinkingDisclosure(text: "Checking the scopes.", isStreaming: false, duration: 2, mode: .alwaysCollapsed)
        #expect(height(call, insideReceipt: true) == StepRowMetrics.minHeight)
        #expect(height(thought, insideReceipt: true) == StepRowMetrics.minHeight)
        #expect(height(call, insideReceipt: false) == 44)
    }
}
