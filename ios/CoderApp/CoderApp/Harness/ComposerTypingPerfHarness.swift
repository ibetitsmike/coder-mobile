#if DEBUG
import CoderModels
import ConversationFeature
import SwiftUI
import UIKit

/// `Debug-ComposerTypingPerf`: types into the chat composer with drafts of
/// 40, 5000 and 20000 characters, 20000 with accented letters, and 20000
/// with invisible characters (the D51 warning). For each draft: `set-<n>` (the draft arrives, 2 s), then
/// `type-<n>` (30 keys, one every 100 ms, at the end of the text). Keys go
/// through `UITextView.insertText`, the keyboard's own entry point, and
/// drafts persist to `UserDefaults` as in the app.
@MainActor
enum ComposerTypingPerfHarness {
    nonisolated static func draft(_ count: Int, invisible: Bool, accented: Bool = false) -> String {
        let sentence = accented
            ? "La file du provisionneur se vide par priorité, mais acquireJob garde le verrou pendant qu'il décode la requête. "
            : "The provisioner queue drains in priority order, but acquireJob holds the lock while it decodes the payload. "
        var text = ""
        var paragraph = 0
        while text.count < count {
            text += sentence
            if text.count / 600 > paragraph {
                paragraph += 1
                text += "\n\n"
            }
            if invisible, text.count / 700 > paragraph / 2 { text += "\u{200B}" }
        }
        return String(text.prefix(count))
    }
}

struct HarnessComposerTypingPerf: View {
    @State private var content: AnyView?
    @State private var runner = TypingRunner()

    var body: some View {
        Group {
            if let content { content } else { Color.black }
        }
        .task {
            content = AnyView(HarnessConversation(composer: { [runner] model in
                let composer = ConversationHarness.composer(for: model, drafts: SessionDefaults(.standard).drafts("harness"))
                runner.composer = composer
                return composer
            }))
            await runner.run()
        }
    }
}

@MainActor
private final class TypingRunner {
    var composer: ComposerModel?
    private var phase = "load"
    private var second = 0
    private var windowStart = CACurrentMediaTime()

    func run() async {
        StreamPerfSpans.isActive = true
        _ = StreamPerfSpans.drain()
        TranscriptPerfProbe.shared.begin()
        windowStart = CACurrentMediaTime()
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                if CACurrentMediaTime() - self.windowStart >= 1 { self.newWindow() }
            }
        }
        defer { ticker.cancel() }
        try? await Task.sleep(for: .seconds(3))

        let drafts: [(String, Int, Bool, Bool)] = [
            ("40", 40, false, false), ("5k", 5000, false, false), ("20k", 20000, false, false),
            ("20kAcc", 20000, false, true), ("20kInv", 20000, true, false),
        ]
        for (name, count, invisible, accented) in drafts {
            let text = ComposerTypingPerfHarness.draft(count, invisible: invisible, accented: accented)
            phase = "set-\(name)"
            newWindow()
            composer?.text = text
            try? await Task.sleep(for: .seconds(1))
            guard let view = Self.textView() else {
                print("ComposerTyping no text view")
                break
            }
            view.becomeFirstResponder()
            view.selectedRange = NSRange(location: (view.text as NSString).length, length: 0)
            try? await Task.sleep(for: .seconds(1))
            print("ComposerTyping draft=\(name) chars=\(text.count) invisible=\(composer?.invisibleCharacterCount ?? -1)")
            phase = "type-\(name)"
            newWindow()
            for _ in 0..<30 {
                StreamPerfSpans.measure("harness.insertText") { view.insertText("a") }
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        phase = "end"
        newWindow()
        composer?.text = ""
        try? await Task.sleep(for: .seconds(1.1))
        print("Probe done")
    }

    private static func textView() -> UITextView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var found: UITextView?
        func visit(_ view: UIView) {
            if found == nil, let text = view as? UITextView, String(describing: type(of: text)).contains("ComposerUITextView") {
                found = text
            }
            view.subviews.forEach(visit)
        }
        windows.forEach(visit)
        return found
    }

    private func newWindow() {
        second += 1
        TranscriptPerfProbe.shared.end("ws t=\(second) phase=\(phase)")
        let totals = StreamPerfSpans.drain().sorted { $0.key < $1.key }
        let fields = totals.map { name, total in
            var field = "\(name)=" + String(format: "%.1f/%d/%.1f", total.mainMs, total.mainCount, total.mainMaxMs)
            if total.otherCount > 0 { field += String(format: "/off=%.1f/%d", total.otherMs, total.otherCount) }
            return field
        }
        print("StreamSpans t=\(second) phase=\(phase) " + fields.joined(separator: " "))
        print(String(format: "GitMem t=%d phase=%@ footprintMB=%.1f", second, phase, GitPerfHarness.footprintMB()))
        TranscriptPerfProbe.shared.begin()
        windowStart = CACurrentMediaTime()
    }
}
#endif
