#if DEBUG
import CoderAPI
import CoderModels
import ConversationFeature
import QueryCache
import SwiftUI
import UIKit

/// `Debug-ToolImagePerf`: a chat with twenty full-size computer screenshot
/// results (2560 by 1600, PNG and JPEG in turn), scrolled from the end to the top and back. Phases: load,
/// idle, up, down, idle2. Prints the same window lines as the other perf
/// harnesses.
enum ToolImagePerfHarness {
    static let count = 20

    nonisolated static func pictures() -> (png: String, jpeg: String) {
        let size = CGSize(width: 2560, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = [UIColor(red: 0.12, green: 0.2, blue: 0.35, alpha: 1).cgColor, UIColor(red: 0.85, green: 0.88, blue: 0.93, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            var seed: UInt64 = 42
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31)
            }
            for _ in 0..<400 {
                UIColor(hue: next(), saturation: 0.5, brightness: 0.9, alpha: 0.6).setFill()
                cg.fill(CGRect(x: next() * size.width, y: next() * size.height, width: 20 + next() * 300, height: 10 + next() * 120))
            }
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor.black]
            for row in 0..<60 {
                NSAttributedString(string: "Row \(row): provisioner job \(row * 37) acquired by runner-\(row % 7) in \(row * 3) ms", attributes: attributes)
                    .draw(at: CGPoint(x: 80, y: 40 + CGFloat(row) * 26))
            }
        }
        return (image.pngData()?.base64EncodedString() ?? "", image.jpegData(compressionQuality: 0.8)?.base64EncodedString() ?? "")
    }

    nonisolated static func page(png: String, jpeg: String, now: Date) -> ChatMessagesResponse {
        let n = 21
        var history: [[String: Any]] = []
        var id: Int64 = 0
        func add(_ role: String, _ offset: Int, _ content: [[String: Any]]) {
            id += 1
            history.append([
                "id": id, "chat_id": String(format: "6f1c2a0e-0000-4000-8000-%012d", n),
                "created_at": stamp(now.addingTimeInterval(TimeInterval(offset))), "role": role, "content": content,
            ])
        }
        add("user", -3000, [["type": "text", "text": "Walk through the dashboard pages and take a screenshot of each."]])
        for index in 0..<count {
            let offset = -2900 + index * 100
            add("assistant", offset, [["type": "text", "text": "Page \(index + 1) of \(count)."]] + [call(index)])
            let isPNG = index.isMultiple(of: 2)
            add("tool", offset + 5, [[
                "type": "tool-result", "tool_call_id": "shot\(index)", "tool_name": "computer",
                "result": [["type": "image", "data": isPNG ? png : jpeg, "mime_type": isPNG ? "image/png" : "image/jpeg"]],
            ]])
        }
        add("assistant", -50, [["type": "text", "text": "All twenty pages render; the charts on pages 4 and 12 load slowly."]])
        let object: [String: Any] = ["messages": Array(history.reversed()), "queued_messages": [], "has_more": false]
        let data = try! JSONSerialization.data(withJSONObject: object)
        return try! WireJSON.decoder.decode(ChatMessagesResponse.self, from: data)
    }

    nonisolated private static func call(_ index: Int) -> [String: Any] {
        ["type": "tool-call", "tool_call_id": "shot\(index)", "tool_name": "computer", "args": ["action": "screenshot"]]
    }

    nonisolated private static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }

    @MainActor
    static func model(_ page: ChatMessagesResponse, now: Date) -> ConversationModel {
        let chat = AgentsHarness.chat(21, "Screenshot the dashboard pages", status: "waiting", ago: 20, now: now, extra: [:])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }
}

/// The conversation is built once, outside `body`: `HarnessConversation`'s
/// init reads observable state, so building it in a body that re-renders
/// would loop.
struct HarnessToolImagePerf: View {
    @State private var content: AnyView?
    @State private var runner = Runner()

    var body: some View {
        Group {
            if let content { content } else { Color.black }
        }
        .task { await runner.run { content = $0 } }
    }
}

@MainActor
private final class Runner {
    private var phase = "load"
    private var second = 0
    private var windowStart = CACurrentMediaTime()

    func run(show: (AnyView) -> Void) async {
        let now = Date()
        let page = await Task.detached {
            let (png, jpeg) = ToolImagePerfHarness.pictures()
            print(String(format: "ToolImages png=%.0fKB jpeg=%.0fKB", Double(png.utf8.count) * 0.75 / 1024, Double(jpeg.utf8.count) * 0.75 / 1024))
            return ToolImagePerfHarness.page(png: png, jpeg: jpeg, now: now)
        }.value
        print(String(format: "GitMem t=0 phase=fixture footprintMB=%.1f", GitPerfHarness.footprintMB()))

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

        show(AnyView(HarnessConversation(model: ToolImagePerfHarness.model(page, now: now))))
        try? await Task.sleep(for: .seconds(4))
        phase = "idle"
        try? await Task.sleep(for: .seconds(4))

        let speed = CGFloat(UserDefaults.standard.double(forKey: "CoderToolImagePerfSpeed").nonZero ?? 2500)
        let scroller = GitPerfScroller()
        phase = "up"
        newWindow()
        print("ToolScroll target \(scroller.start(pointsPerSecond: -speed, transcript: true))")
        try? await Task.sleep(for: .seconds(8))
        phase = "down"
        newWindow()
        scroller.reverse()
        try? await Task.sleep(for: .seconds(8))
        scroller.stop()
        print(String(format: "ToolScroll distance=%.0f", scroller.distance))
        phase = "idle2"
        newWindow()
        try? await Task.sleep(for: .seconds(4))
        phase = "end"
        newWindow()
        try? await Task.sleep(for: .seconds(1.1))
        print("Probe done")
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

private extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
#endif
