#if DEBUG
import AVFoundation
import CoderAPI
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import UIKit

/// Conversations for checking the turn's Sources pill, web_search found
/// pages, and tool images, with no network access.
@MainActor
enum ToolMediaHarness {
    /// A finished turn whose answer cites four pages (three https hosts and
    /// one ftp) after a web_search call that found three, then a second turn
    /// that is still running and so has no pill yet.
    static func turnSourcesModel() -> ConversationModel {
        let now = Date()
        let n = 12
        let chat = AgentsHarness.chat(n, "Check the Go toolchain pin", status: "running", ago: 20, now: now, extra: [:])
        let found: [(String, String)] = [
            ("https://go.dev/doc/go1.25", "Go 1.25 Release Notes"),
            ("https://pkg.go.dev/time", "time package"),
            ("https://github.com/golang/go/issues/71234", "cmd/go: toolchain directive ignores GOTOOLCHAIN=local"),
        ]
        var search: [[String: Any]] = [[
            "type": "tool-call", "tool_call_id": "ws1", "tool_name": "web_search", "provider_executed": true,
            "args": ["query": "Go 1.25 release notes toolchain directive"],
        ]]
        search += found.map { ["type": "source", "tool_call_id": "ws1", "url": $0.0, "title": $0.1] }
        search.append([
            "type": "tool-result", "tool_call_id": "ws1", "tool_name": "web_search", "provider_executed": true, "result": [:],
        ])
        let answer = """
        Go 1.25 keeps the `toolchain` directive semantics, so our `go 1.24` pin with `toolchain go1.24.6` still \
        builds the same way. Two things to watch: the `time` package now rounds monotonic readings differently in \
        tests, and the open issue about `GOTOOLCHAIN=local` means CI should set the version explicitly. The mirror \
        we use for air-gapped builds already carries the 1.25 archives.
        """
        let citations: [[String: Any]] = [
            ["type": "source", "url": "https://go.dev/doc/go1.25", "title": "Go 1.25 Release Notes"],
            ["type": "source", "url": "https://pkg.go.dev/time", "title": "time package"],
            ["type": "source", "url": "https://github.com/golang/go/issues/71234", "title": ""],
            ["type": "source", "url": "ftp://mirror.example.com/pub/golang/go1.25.linux-amd64.tar.gz", "title": "Go mirror"],
        ]
        let history: [[String: Any]] = [
            message(n, 1, "user", now, -300, [["type": "text", "text": "Does the new Go release change anything for our toolchain pin?"]]),
            message(n, 2, "assistant", now, -280, search + [["type": "text", "text": answer]] + citations),
            message(n, 3, "user", now, -40, [["type": "text", "text": "Bump the pin to 1.25 and run the build."]]),
            message(n, 4, "assistant", now, -30, [
                ["type": "text", "text": "Updating `go.mod` and running the build."],
                ["type": "tool-call", "tool_call_id": "run1", "tool_name": "execute", "args": ["command": "go build ./..."]],
            ]),
        ]
        return model(n, chat, history)
    }

    /// A computer tool screenshot, an MCP tool's image result with text, and
    /// an MCP tool's audio result that cannot be previewed.
    static func toolImagesModel() -> ConversationModel {
        let now = Date()
        let n = 13
        let chat = AgentsHarness.chat(n, "Check the login page layout", status: "waiting", ago: 20, now: now, extra: [:])
        let history: [[String: Any]] = [
            message(n, 1, "user", now, -300, [["type": "text", "text": "Open the login page and show me how it looks."]]),
            message(n, 2, "assistant", now, -290, [
                ["type": "tool-call", "tool_call_id": "shot1", "tool_name": "computer", "args": ["action": "screenshot"]],
            ]),
            message(n, 3, "tool", now, -285, [[
                "type": "tool-result", "tool_call_id": "shot1", "tool_name": "computer",
                "result": [["type": "image", "data": screenshot(), "mime_type": "image/png"]],
            ]]),
            message(n, 4, "assistant", now, -280, [
                ["type": "tool-call", "tool_call_id": "chart1", "tool_name": "metrics__render_chart", "args": ["metric": "login_latency_p95"]],
            ]),
            message(n, 5, "tool", now, -275, [[
                "type": "tool-result", "tool_call_id": "chart1", "tool_name": "metrics__render_chart", "is_media": true,
                "result": ["data": chart(), "mime_type": "image/png", "text": "p95 login latency over the last 24 hours"],
            ]]),
            message(n, 6, "assistant", now, -270, [
                ["type": "tool-call", "tool_call_id": "audio1", "tool_name": "metrics__record_alert", "args": ["alert": "login"]],
            ]),
            message(n, 7, "tool", now, -265, [[
                "type": "tool-result", "tool_call_id": "audio1", "tool_name": "metrics__record_alert", "is_media": true,
                "result": ["data": "UklGRiQAAABXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YQAAAAA=", "mime_type": "audio/wav"],
            ]]),
            message(n, 8, "assistant", now, -260, waitCall("wait1")),
            message(n, 9, "tool", now, -200, waitResult("wait1", recording: "rec-1", thumbnail: "thumb-1")),
            message(n, 10, "assistant", now, -190, waitCall("wait2")),
            message(n, 11, "tool", now, -150, waitResult("wait2", recording: "rec-2", thumbnail: "thumb-2")),
            message(n, 12, "assistant", now, -140, waitCall("wait3")),
            message(n, 13, "tool", now, -100, waitResult("wait3", recording: "rec-3", thumbnail: "thumb-missing")),
            message(n, 14, "assistant", now, -90, [["type": "text", "text": "The login form is centered and the latency chart is flat."]]),
        ]
        return model(n, chat, history)
    }

    /// `Debug-ToolMCPIcons`: calls to two servers with an icon and to one
    /// without, which keeps the wrench.
    static func mcpToolsModel() -> ConversationModel {
        let now = Date()
        let n = 15
        let servers = SettingsHarness.mcpServers()
        let chat = AgentsHarness.chat(n, "Find the sign-in issue", status: "waiting", ago: 20, now: now, extra: [
            "mcp_server_ids": servers.map(\.id),
        ])
        var history: [[String: Any]] = [
            message(n, 1, "user", now, -300, [["type": "text", "text": "Find the sign-in issue and its docs."]]),
        ]
        for (index, (server, tool)) in zip(servers, ["search_issues", "list_issues", "search_docs"]).enumerated() {
            let name = "\(server.slug)__\(tool)"
            let id = Int64(2 + index * 2)
            history.append(message(n, id, "assistant", now, -290 + Double(index * 10), [
                ["type": "tool-call", "tool_call_id": name, "tool_name": name, "mcp_server_config_id": server.id,
                 "args": index == 0 ? ["query": "sign-in", "model_intent": "looking for the sign-in issue"] : ["query": "sign-in"]],
            ]))
            history.append(message(n, id + 1, "tool", now, -285 + Double(index * 10), [
                ["type": "tool-result", "tool_call_id": name, "tool_name": name, "mcp_server_config_id": server.id, "result": ["output": "1 match"]],
            ]))
        }
        history.append(message(n, 8, "assistant", now, -250, [
            ["type": "tool-call", "tool_call_id": "find", "tool_name": "find_tools", "args": ["queries": ["issues"]]],
        ]))
        history.append(message(n, 9, "tool", now, -245, [[
            "type": "tool-result", "tool_call_id": "find", "tool_name": "find_tools",
            "result": ["matches": [
                ["name": "\(servers[0].slug)__search_issues", "description": "Searches issues."],
                ["name": "\(servers[1].slug)__create_issue", "description": "Creates an issue in the given project.\n\nThe title is required. The description takes Markdown, and labels, an assignee and a priority are optional. Returns the new issue with its identifier and URL, so later calls can refer to it."],
                ["name": "execute", "description": "Runs a command in the workspace."],
            ]],
        ]]))
        history.append(message(n, 10, "assistant", now, -200, [["type": "text", "text": "Issue 42 covers it."]]))
        return model(n, chat, history)
    }

    /// `Debug-ToolImageSizes`: a tall phone screenshot, a small image and a
    /// wide one, for the web's `max-h-96` cap and its no-upscale rule.
    static func toolImageSizesModel() -> ConversationModel {
        let now = Date()
        let n = 14
        let chat = AgentsHarness.chat(n, "Check the mobile login page", status: "waiting", ago: 20, now: now, extra: [:])
        let images: [(String, CGSize)] = [
            ("tall", CGSize(width: 1179, height: 2556)), ("small", CGSize(width: 240, height: 150)),
            ("wide", CGSize(width: 1280, height: 800)),
        ]
        var history: [[String: Any]] = [
            message(n, 1, "user", now, -300, [["type": "text", "text": "Take screenshots of the login page on each size."]]),
        ]
        for (index, (name, size)) in images.enumerated() {
            let id = Int64(2 + index * 2)
            history.append(message(n, id, "assistant", now, -290 + Double(index * 10), [
                ["type": "tool-call", "tool_call_id": name, "tool_name": "computer", "args": ["action": "screenshot"]],
            ]))
            history.append(message(n, id + 1, "tool", now, -285 + Double(index * 10), [[
                "type": "tool-result", "tool_call_id": name, "tool_name": "computer",
                "result": [["type": "image", "data": framed(size), "mime_type": "image/png"]],
            ]]))
        }
        history.append(message(n, 9, "assistant", now, -200, [["type": "text", "text": "All three sizes render the form."]]))
        return model(n, chat, history)
    }

    /// A gray page with a darker frame and a centered card, so its edges
    /// and aspect are easy to see.
    nonisolated private static func framed(_ size: CGSize) -> String {
        png(size) { context, size in
            UIColor(white: 0.55, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.04, dy: size.width * 0.04))
            UIColor.white.setFill()
            UIBezierPath(
                roundedRect: CGRect(x: size.width * 0.2, y: size.height * 0.3, width: size.width * 0.6, height: size.height * 0.3),
                cornerRadius: size.width * 0.03
            ).fill()
        }
    }

    /// A list_templates card whose named entries link to their template
    /// pages, a list_agents card whose entry with a chat ID links to it, and
    /// a create_workspace card with its workspace link.
    static func toolLinksModel() -> ConversationModel {
        let now = Date()
        let n = 15
        let chat = AgentsHarness.chat(n, "Pick a template for the docs site", status: "waiting", ago: 20, now: now, extra: [:])
        let history: [[String: Any]] = [
            message(n, 1, "user", now, -300, [["type": "text", "text": "Which templates can I use for the docs site?"]]),
            message(n, 2, "assistant", now, -290, [
                ["type": "tool-call", "tool_call_id": "tpl1", "tool_name": "list_templates", "args": [:]],
            ]),
            message(n, 3, "tool", now, -285, [[
                "type": "tool-result", "tool_call_id": "tpl1", "tool_name": "list_templates",
                "result": [
                    "templates": [
                        ["name": "docker-dev", "display_name": "Docker development"],
                        ["name": "kubernetes"],
                        ["display_name": "Unnamed template"],
                    ],
                    "count": 3,
                ],
            ]]),
            message(n, 4, "assistant", now, -280, [
                ["type": "tool-call", "tool_call_id": "agents1", "tool_name": "list_agents", "args": [:]],
            ]),
            message(n, 5, "tool", now, -275, [[
                "type": "tool-result", "tool_call_id": "agents1", "tool_name": "list_agents",
                "result": [
                    "agents": [
                        ["title": "Docs build check", "type": "explore", "status": "completed",
                         "chat_id": "6f1c2a0e-0000-4000-8000-000000000016"],
                        ["title": "Link checker", "type": "general", "status": "running"],
                    ],
                    "total": 2,
                ],
            ]]),
            message(n, 6, "assistant", now, -270, [
                ["type": "tool-call", "tool_call_id": "ws1", "tool_name": "create_workspace", "args": ["template": "docker-dev"]],
            ]),
            message(n, 7, "tool", now, -240, [[
                "type": "tool-result", "tool_call_id": "ws1", "tool_name": "create_workspace",
                "result": ["created": true, "owner_name": "jordan", "workspace_name": "docs-site"],
            ]]),
            message(n, 8, "assistant", now, -230, [["type": "text", "text": "Docker development fits the docs site, and docs-site is up."]]),
        ]
        return model(n, chat, history)
    }

    private static func waitCall(_ id: String) -> [[String: Any]] {
        [["type": "tool-call", "tool_call_id": id, "tool_name": "wait_agent", "args": [
            "chat_id": "6f1c2a0e-0000-4000-8000-000000000014", "title": "Login page check", "type": "computer_use",
        ]]]
    }

    private static func waitResult(_ id: String, recording: String, thumbnail: String) -> [[String: Any]] {
        [[
            "type": "tool-result", "tool_call_id": id, "tool_name": "wait_agent",
            "result": [
                "chat_id": "6f1c2a0e-0000-4000-8000-000000000014", "status": "completed",
                "report": "The login form renders centered at 1280 by 800.",
                "recording_file_id": recording, "thumbnail_file_id": thumbnail,
            ],
        ]]
    }

    /// Serves the recordings: the first plays, the second has been evicted
    /// from the chat, and the third has lost its thumbnail.
    static func recordingLoader() -> AttachmentLoader {
        let loader = AttachmentLoader(
            cache: AttachmentCache(root: FileManager.default.temporaryDirectory.appendingPathComponent("HarnessRecordings-\(UUID().uuidString)"))
        ) { id in
            switch id {
            case "thumb-1", "thumb-2":
                guard let data = Data(base64Encoded: screenshot()),
                      let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.8) else { break }
                return jpeg
            case "rec-1", "rec-3":
                return try await video()
            default:
                break
            }
            throw APIError.http(status: 404, response: nil, body: nil)
        }
        loader.markExpired(fileID: "rec-2")
        return loader
    }

    /// A two second MP4 of the drawn login page.
    nonisolated private static func video() async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("harness-recording-\(UUID().uuidString).mp4")
        let size = CGSize(width: 640, height: 400)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        guard let data = Data(base64Encoded: screenshot()), let frame = UIImage(data: data)?.cgImage else {
            throw APIError.http(status: 500, response: nil, body: nil)
        }
        for index in 0..<20 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            guard let pool = adaptor.pixelBufferPool else { break }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { break }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
            ) {
                context.draw(frame, in: CGRect(origin: .zero, size: size))
                context.setFillColor(UIColor.systemBlue.cgColor)
                context.fill(CGRect(x: CGFloat(index) * 30, y: 20, width: 24, height: 24))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url)
    }

    static func model(_ n: Int, _ chat: Chat, _ history: [[String: Any]]) -> ConversationModel {
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } }
        )
        return ConversationModel(chatID: chat.id, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    static func message(
        _ n: Int, _ id: Int64, _ role: String, _ now: Date, _ offset: TimeInterval, _ content: [[String: Any]]
    ) -> [String: Any] {
        [
            "id": id, "chat_id": String(format: "6f1c2a0e-0000-4000-8000-%012d", n),
            "created_at": AgentsHarness.stamp(now.addingTimeInterval(offset)), "role": role, "content": content,
        ]
    }

    /// A drawn browser window with a login form, as base64 PNG.
    nonisolated private static func screenshot() -> String {
        png(CGSize(width: 1280, height: 800)) { context, size in
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.82, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: 56))
            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 160, y: 14, width: 960, height: 28), cornerRadius: 14).fill()
            UIBezierPath(roundedRect: CGRect(x: 440, y: 200, width: 400, height: 400), cornerRadius: 16).fill()
            let title = NSAttributedString(string: "Sign in to Coder", attributes: [
                .font: UIFont.systemFont(ofSize: 30, weight: .semibold), .foregroundColor: UIColor.black,
            ])
            title.draw(at: CGPoint(x: 520, y: 240))
            UIColor(white: 0.88, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 480, y: 320, width: 320, height: 48), cornerRadius: 8).fill()
            UIBezierPath(roundedRect: CGRect(x: 480, y: 390, width: 320, height: 48), cornerRadius: 8).fill()
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(x: 480, y: 480, width: 320, height: 52), cornerRadius: 8).fill()
        }
    }

    /// A drawn line chart, as base64 PNG.
    nonisolated private static func chart() -> String {
        png(CGSize(width: 800, height: 400)) { context, size in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.85, alpha: 1).setStroke()
            for row in 1...4 {
                let y = CGFloat(row) * size.height / 5
                let grid = UIBezierPath()
                grid.move(to: CGPoint(x: 40, y: y))
                grid.addLine(to: CGPoint(x: size.width - 20, y: y))
                grid.stroke()
            }
            let values: [CGFloat] = [0.55, 0.5, 0.58, 0.52, 0.47, 0.5, 0.62, 0.54, 0.49, 0.51, 0.48, 0.5]
            let line = UIBezierPath()
            for (index, value) in values.enumerated() {
                let point = CGPoint(
                    x: 40 + CGFloat(index) * (size.width - 60) / CGFloat(values.count - 1),
                    y: size.height * value
                )
                index == 0 ? line.move(to: point) : line.addLine(to: point)
            }
            line.lineWidth = 4
            UIColor.systemBlue.setStroke()
            line.stroke()
        }
    }

    nonisolated private static func png(_ size: CGSize, draw: (CGContext, CGSize) -> Void) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .pngData { draw($0.cgContext, size) }
            .base64EncodedString()
    }
}
#endif
