import DiffKit
import Foundation
import Testing
import UIKit
@testable import PanelFeature

@MainActor
struct InlineHiddenLinesTests {
    @Test func inlineCollectionShowsOpenedHiddenLines() async throws {
        let text = WorkspaceText(
            (1...9).map { "line \($0)\n" }.joined() + "a := 1\nb := 3\nc := 4\nd := 5\n"
        )
        let files = LocalFileReader(
            isAvailable: { _ in true },
            read: { _, _ in text }
        )
        let (model, _, harness) = await makeAccessModel(
            chat: makeChat(extra: ["workspace_id": "ws-1"]), localFiles: files
        )
        let file = try #require(model.currentFiles.first)
        await model.checkFileAccess()
        var display = try #require(model.hiddenLines(in: file))
        let controller = InlineDiffViewController(model: model, showsDeploymentLinks: false)
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        controller.view.layoutIfNeeded()
        let collection = try #require(controller.view.subviews.compactMap { $0 as? InlineDiffCollectionView }.first)
        controller.apply(files: model.currentFiles, hidden: [file.name: display], commentBox: nil, wraps: false, typeSize: .large)
        let before = collection.numberOfItems(inSection: 1)
        #expect(before == display.expanded.rows(layout: .unified).count)
        let hidden = try #require(display.expanded.hidden[0])
        await model.openHiddenLines(hidden, .end, in: file)
        display = try #require(model.hiddenLines(in: file))
        controller.apply(files: model.currentFiles, hidden: [file.name: display], commentBox: nil, wraps: false, typeSize: .large)
        let after = collection.numberOfItems(inSection: 1)
        #expect(after == display.expanded.rows(layout: .unified).count)
        #expect(before != after)
        await harness.finish()
    }
}
