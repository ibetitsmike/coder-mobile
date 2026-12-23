import SwiftUI
import Testing
import UIKit
@testable import ConversationFeature

@MainActor
@Suite("Tool body height")
struct ToolBodyHeightTests {
    private func height(lines: Int, offered: CGFloat) -> CGFloat {
        let output = (1...lines).map { "line \($0)" }.joined(separator: "\n")
        let body = ToolBody.terminal(command: "make", blocks: [ExecuteRenderData.Block(kind: .output, text: output)], runningSince: nil)
        let host = UIHostingController(rootView: ToolBodyView(body: body, isCapped: true))
        return host.sizeThatFits(in: CGSize(width: 390, height: offered)).height
    }

    @Test("A preview is as tall as its content up to the cap, whatever room it gets")
    func ignoresSpareRoom() {
        let short = height(lines: 1, offered: 0)
        #expect(short > 0 && short < 100)
        #expect(height(lines: 1, offered: 1000) == short)
        #expect(height(lines: 60, offered: 1000) == 256)
    }
}
