import SwiftUI
import UIKit

/// Asks what to do with a share whose chat belongs to a sign-in that has ended. Every window asks,
/// and an answer in one ends the question in all. Not a SwiftUI alert: a page under a sheet cannot
/// present one, and a question that nobody sees would hold back every later share.
struct ShareQuestion: ViewModifier {
    let model: AppModel
    @State private var anchor = WindowAnchor()

    func body(content: Content) -> some View {
        content
            .background { WindowAnchorView(anchor: anchor) }
            .task(id: model.endedShare) {
                guard model.endedShare != nil else { return }
                var shown: UIAlertController?
                // A sheet can open or close around the question and take it along, so it comes back
                // until it is answered.
                while !Task.isCancelled {
                    if shown?.presentingViewController == nil { shown = present() }
                    try? await Task.sleep(for: .milliseconds(300))
                }
                shown?.presentingViewController?.dismiss(animated: true)
            }
    }

    /// Nil while something else is on its way in or out, or another alert shows.
    private func present() -> UIAlertController? {
        guard var top = anchor.window?.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        guard !top.isBeingPresented, !top.isBeingDismissed, !(top is UIAlertController) else { return nil }
        let host = model.sharedSession?.account.deployment.displayHost ?? ""
        let alert = UIAlertController(
            title: String(localized: "Couldn't Add to the Chat"),
            message: String(localized: "The sign-in that this chat belonged to has ended. You can start a new chat on \(host) with what you shared."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "New chat"), style: .default) { _ in model.startNewChatWithEndedShare() })
        alert.addAction(UIAlertAction(title: String(localized: "Discard"), style: .destructive) { _ in model.discardEndedShare() })
        top.present(alert, animated: true)
        return alert
    }
}
