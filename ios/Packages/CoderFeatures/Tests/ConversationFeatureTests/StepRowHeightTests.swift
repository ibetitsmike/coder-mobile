@testable import ConversationFeature
import SwiftUI
import Testing
import UIKit

@MainActor
@Suite("Open steps card rows")
struct StepRowHeightTests {
    private func height(_ view: some View, insideReceipt: Bool, size: DynamicTypeSize = .large) -> CGFloat {
        UIHostingController(rootView: view.environment(\.insideReceipt, insideReceipt).environment(\.dynamicTypeSize, size))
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

    @Test("Tool rows keep their height with facts and actions")
    func toolRows() {
        let failed = ToolPresentation(
            icon: "exclamationmark.triangle",
            label: "Failed call",
            trailing: .badge("Failed", .error),
            body: .text("Failed", isError: true),
            errorMessage: "Failed",
            status: .error,
            isError: true
        )
        let running = ToolPresentation(
            icon: "apple.terminal",
            label: "Running call",
            errorMessage: "",
            status: .running,
            isError: false
        )
        let diff = ToolPresentation(
            icon: "wrench",
            label: "Changed files",
            trailing: .diffStat(additions: 2, deletions: 1),
            errorMessage: "",
            status: .completed,
            isError: false
        )
        let linked = ToolPresentation(
            icon: "wrench",
            label: "Linked call",
            errorMessage: "",
            status: .completed,
            isError: false,
            link: .chat(id: "chat")
        )
        let linkedCard = ToolCardView(presentation: linked)
            .environment(\.openToolLink, OpenToolLinkAction { _ in })

        #expect(height(ToolCardView(presentation: failed), insideReceipt: true) == StepRowMetrics.minHeight)
        #expect(height(ToolCardView(presentation: running), insideReceipt: true) == StepRowMetrics.minHeight)
        #expect(height(ToolCardView(presentation: diff), insideReceipt: true) == StepRowMetrics.minHeight)
        #expect(height(linkedCard, insideReceipt: true) == StepRowMetrics.minHeight)
    }

    @Test("A running call with a start time keeps its 32 pt row height")
    func runningCallWithStartedAt() {
        var presentation = ToolPresentation(
            icon: "apple.terminal",
            label: "Running call",
            errorMessage: "",
            status: .running,
            isError: false
        )
        presentation.startedAt = .now

        #expect(height(ToolCardView(presentation: presentation), insideReceipt: true, size: .large) == 32)
    }

    @Test(arguments: [DynamicTypeSize.xSmall, .large, .xxLarge, .accessibility3])
    func thoughtAndToolRowsHaveSameHeight(size: DynamicTypeSize) {
        let call = ToolCardView(presentation: ToolPresentation(
            icon: "wrench",
            label: "Ran ls",
            errorMessage: "",
            status: .completed,
            isError: false
        ))
        let thought = ThinkingDisclosure(text: "Ran ls", isStreaming: false, duration: nil, mode: .alwaysCollapsed)

        #expect(height(call, insideReceipt: true, size: size) == height(thought, insideReceipt: true, size: size))
    }
}
