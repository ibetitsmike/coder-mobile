import CoderRealtime
import CoderTestSupport
import Foundation
import Testing
@testable import PanelFeature

@MainActor
struct PreviewAutoRefreshTests {
    /// `auto_refresh` in `shared/fixtures/contracts/live-previews.json`, for both apps.
    @Test func followsTheSharedCases() throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/live-previews.json"))
        let cases = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["auto_refresh"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        for item in cases {
            let refresh = PreviewAutoRefresh { AsyncStream { $0.finish() } }
            for (index, step) in try #require(item["steps"] as? [[String: Any]]).enumerated() {
                switch step["event"] as? String {
                case "open":
                    refresh.handle(.open)
                case "message":
                    let body = try JSONSerialization.data(withJSONObject: step.filter { ["revision", "truncated"].contains($0.key) })
                    refresh.handle(.frame(.text(String(decoding: body, as: UTF8.self))))
                case "disconnect":
                    refresh.handle(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: Date())))
                case "close":
                    let closed = SocketClosed(httpStatus: step["http_status"] as? Int, closeCode: step["code"] as? Int)
                    #expect(isPreviewWatchUnavailable(closed))
                    refresh.handle(.closed(closed))
                case "off": refresh.isOn = false
                case "on": refresh.isOn = true
                case "reopen": refresh.previewReopened()
                default: Issue.record("unknown step")
                }
                let comment = Comment(rawValue: "\(item["name"] ?? ""), step \(index)")
                #expect((refresh.isOffered ? refresh.label : nil) == step["label"] as? String, comment)
                #expect(refresh.changes == step["changes"] as? Int, comment)
                #expect(refresh.shouldWatch == step["watches"] as? Bool, comment)
            }
        }
    }

    @Test func aDropIsRetried() {
        #expect(!isPreviewWatchUnavailable(SocketClosed(closeCode: 1006)))
        #expect(!isPreviewWatchUnavailable(SocketClosed(httpStatus: 503)))
    }
}
